ALTER TABLE public.submission_tokens ADD COLUMN id uuid NOT NULL DEFAULT gen_random_uuid() UNIQUE;
CREATE INDEX ingredient_aliases_ingredient ON public.ingredient_aliases(ingredient_id);

CREATE OR REPLACE FUNCTION public.search_ingredient_catalog(p_query text, p_limit int DEFAULT 10)
RETURNS TABLE(ingredient_id uuid, inci_name text, match_source text, confidence real)
LANGUAGE sql STABLE SET search_path = public, extensions, pg_temp AS $$
  WITH query AS (
    SELECT inci_normalize(p_query) AS term,
      regexp_split_to_array(inci_normalize(p_query), ' +') AS words
  ), candidates AS (
    SELECT i.id, i.inci_name,
      CASE WHEN inci_normalize(i.inci_name) = q.term THEN 0
        WHEN q.term = ANY(a.names) THEN 1
        WHEN starts_with(inci_normalize(i.inci_name), q.term)
          OR EXISTS (SELECT 1 FROM unnest(a.names) n WHERE starts_with(n, q.term)) THEN 2
        WHEN NOT EXISTS (SELECT 1 FROM unnest(q.words) w WHERE strpos(inci_normalize(i.inci_name), w) = 0) THEN 3
        WHEN NOT EXISTS (SELECT 1 FROM unnest(q.words) w
          WHERE strpos(inci_normalize(i.inci_name) || ' ' || array_to_string(a.names, ' '), w) = 0) THEN 4
        ELSE 5 END AS rank,
      greatest(similarity(inci_normalize(i.inci_name), q.term),
        coalesce((SELECT max(similarity(n, q.term)) FROM unnest(a.names) n), 0)) AS fuzzy
    FROM ingredients i CROSS JOIN query q
    CROSS JOIN LATERAL (SELECT coalesce(array_agg(alias_normalized), ARRAY[]::text[]) AS names
      FROM ingredient_aliases WHERE ingredient_id = i.id) a
    WHERE i.merged_into_id IS NULL AND q.term <> ''
  ) SELECT id, c.inci_name,
      CASE rank WHEN 0 THEN 'exact' WHEN 1 THEN 'alias' ELSE 'fuzzy' END,
      CASE rank WHEN 0 THEN 1::real WHEN 1 THEN 0.99::real WHEN 2 THEN 0.9::real
        WHEN 3 THEN 0.8::real WHEN 4 THEN 0.7::real ELSE least(fuzzy, 0.69)::real END
    FROM candidates c WHERE rank < 5 OR fuzzy > 0.2
    ORDER BY rank, fuzzy DESC, c.inci_name, id LIMIT least(greatest(p_limit, 1), 100);
$$;

CREATE FUNCTION public.deterministic_ingredient_match(p_text text)
RETURNS TABLE(id uuid, source text, confidence real)
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  SELECT i.id, 'exact'::text AS source, 1::real AS confidence FROM ingredients i
    WHERE i.merged_into_id IS NULL AND inci_normalize(i.inci_name) = inci_normalize(p_text)
  UNION ALL
  SELECT i.id, 'alias'::text, 0.99::real FROM ingredients i JOIN ingredient_aliases a ON a.ingredient_id = i.id
    WHERE i.merged_into_id IS NULL AND a.alias_normalized = inci_normalize(p_text)
  ORDER BY confidence DESC, id LIMIT 1;
$$;

CREATE FUNCTION public.rematch_submission_tokens(p_submission_id uuid) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); s submissions; t submission_tokens;
  v_match record; v_count int := 0; v_before jsonb;
BEGIN
  SELECT * INTO STRICT s FROM submissions WHERE id = p_submission_id FOR UPDATE;
  IF s.status NOT IN ('ready', 'pending') THEN RAISE EXCEPTION 'submission is closed'; END IF;
  SELECT coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) INTO v_before
    FROM submission_tokens x WHERE submission_id = s.id AND resolution = 'pending' AND ingredient_id IS NULL;
  FOR t IN SELECT * FROM submission_tokens WHERE submission_id = s.id AND resolution = 'pending' AND ingredient_id IS NULL FOR UPDATE LOOP
    SELECT * INTO v_match FROM deterministic_ingredient_match(t.raw_text);
    UPDATE submission_tokens SET normalized = inci_normalize(raw_text), suggested_ingredient_id = v_match.id,
      suggestion_source = v_match.source, confidence = v_match.confidence
      WHERE id = t.id;
    IF v_match.id IS NOT NULL THEN v_count := v_count + 1; END IF;
  END LOOP;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor)
    VALUES ('submission', s.id, 'rematch', v_before,
      (SELECT coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) FROM submission_tokens x WHERE submission_id = s.id AND resolution = 'pending' AND ingredient_id IS NULL), v_actor);
  RETURN v_count;
END;
$$;

CREATE FUNCTION public.update_submission_token_text(p_token_id uuid, p_raw_text text) RETURNS public.submission_tokens
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); t submission_tokens; v_after submission_tokens; v_submission uuid; v_match record;
BEGIN
  IF coalesce(inci_normalize(p_raw_text), '') = '' THEN RAISE EXCEPTION 'ingredient label text required'; END IF;
  SELECT submission_id INTO STRICT v_submission FROM submission_tokens WHERE id = p_token_id;
  PERFORM 1 FROM submissions WHERE id = v_submission AND status IN ('ready', 'pending') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'submission is closed'; END IF;
  SELECT * INTO STRICT t FROM submission_tokens WHERE id = p_token_id FOR UPDATE;
  IF t.raw_text IS NOT DISTINCT FROM btrim(p_raw_text) THEN RETURN t; END IF;
  SELECT * INTO v_match FROM deterministic_ingredient_match(p_raw_text);
  UPDATE submission_tokens SET raw_text = btrim(p_raw_text), normalized = inci_normalize(p_raw_text),
    resolution = 'pending', ingredient_id = NULL, suggested_ingredient_id = v_match.id,
    suggestion_source = v_match.source, confidence = v_match.confidence WHERE id = p_token_id;
  SELECT * INTO STRICT v_after FROM submission_tokens WHERE id = p_token_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor)
    VALUES ('submission', v_submission, 'edit_token', to_jsonb(t), to_jsonb(v_after), v_actor);
  RETURN v_after;
END;
$$;

CREATE FUNCTION public.rematch_open_submissions() RETURNS TABLE(submissions_checked int, tokens_matched int)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE s record;
BEGIN
  PERFORM require_glowly_curator();
  submissions_checked := 0; tokens_matched := 0;
  FOR s IN SELECT id FROM submissions WHERE status = 'ready' ORDER BY id FOR UPDATE LOOP
    tokens_matched := tokens_matched + rematch_submission_tokens(s.id);
    submissions_checked := submissions_checked + 1;
  END LOOP;
  RETURN NEXT;
END;
$$;

CREATE FUNCTION public.apply_cosing_verification(p_id uuid, p_record jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid; i ingredients; v_source uuid; v_ref text := p_record->>'substanceId';
  v_alias text; v_function text; v_function_id uuid;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN v_actor := require_glowly_curator(); END IF;
  IF v_ref IS NULL OR v_ref !~ '^[0-9]+$' OR coalesce(btrim(p_record->>'inciName'), '') = '' THEN
    RAISE EXCEPTION 'valid CosIng identity required';
  END IF;
  LOCK TABLE ingredients IN SHARE ROW EXCLUSIVE MODE;
  SELECT * INTO STRICT i FROM ingredients WHERE id = p_id FOR UPDATE;
  IF i.merged_into_id IS NOT NULL THEN RAISE EXCEPTION 'ingredient is merged'; END IF;
  IF inci_normalize(i.inci_name) <> inci_normalize(p_record->>'inciName') THEN RAISE EXCEPTION 'exact CosIng name required'; END IF;
  IF nullif(btrim(i.cosing_ref_no), '') IS NOT NULL AND i.cosing_ref_no <> v_ref THEN RAISE EXCEPTION 'CosIng reference mismatch'; END IF;
  INSERT INTO sources(url) VALUES ('https://ec.europa.eu/growth/tools-databases/cosing/details/' || v_ref)
    ON CONFLICT (url) DO UPDATE SET url = excluded.url RETURNING id INTO v_source;
  INSERT INTO ingredient_sources(ingredient_id, source_id, supports) VALUES (p_id, v_source, 'existence') ON CONFLICT DO NOTHING;
  FOR v_alias IN SELECT DISTINCT btrim(value) FROM jsonb_array_elements_text(coalesce(p_record->'otherNames', '[]'::jsonb)) LOOP
    IF inci_normalize(v_alias) <> '' AND NOT EXISTS (SELECT 1 FROM ingredients
      WHERE id <> p_id AND merged_into_id IS NULL AND inci_normalize(inci_name) = inci_normalize(v_alias)) THEN
      INSERT INTO ingredient_aliases(ingredient_id, alias, alias_normalized) VALUES (p_id, v_alias, inci_normalize(v_alias)) ON CONFLICT DO NOTHING;
    END IF;
  END LOOP;
  FOR v_function IN SELECT DISTINCT btrim(value) FROM jsonb_array_elements_text(coalesce(p_record->'functionName', '[]'::jsonb)) WHERE btrim(value) <> '' LOOP
    SELECT id INTO v_function_id FROM functions WHERE lower(label) = lower(v_function) OR code = lower(regexp_replace(v_function, '[^a-zA-Z0-9]+', '_', 'g')) ORDER BY id LIMIT 1;
    IF NOT FOUND THEN
      INSERT INTO functions(code, label) VALUES (lower(regexp_replace(v_function, '[^a-zA-Z0-9]+', '_', 'g')), v_function)
        ON CONFLICT (code) DO UPDATE SET code = excluded.code RETURNING id INTO v_function_id;
    END IF;
    INSERT INTO ingredient_functions(ingredient_id, function_id, source_id) VALUES (p_id, v_function_id, v_source) ON CONFLICT DO NOTHING;
  END LOOP;
  UPDATE ingredients SET cosing_ref_no = coalesce(nullif(btrim(cosing_ref_no), ''), v_ref),
    cas_no = coalesce(nullif(btrim(cas_no), ''), nullif(btrim(p_record->>'casNo'), '')),
    ec_no = coalesce(nullif(btrim(ec_no), ''), nullif(btrim(p_record->>'ecNo'), '')),
    verified_at = now(), verified_by = v_actor WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, payload)
    VALUES ('ingredient', p_id, 'verify', to_jsonb(i), (SELECT to_jsonb(x) FROM ingredients x WHERE id = p_id), v_actor, p_record);
END;
$$;

REVOKE ALL ON FUNCTION public.update_submission_token_text(uuid,text), public.rematch_submission_tokens(uuid), public.rematch_open_submissions() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.update_submission_token_text(uuid,text), public.rematch_submission_tokens(uuid), public.rematch_open_submissions() TO authenticated;
REVOKE ALL ON FUNCTION public.apply_cosing_verification(uuid,jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.apply_cosing_verification(uuid,jsonb) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.deterministic_ingredient_match(text) FROM PUBLIC, anon, authenticated, service_role;
