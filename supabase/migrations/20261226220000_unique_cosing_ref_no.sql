UPDATE public.ingredients SET cosing_ref_no = nullif(btrim(cosing_ref_no), '')
WHERE cosing_ref_no IS NOT NULL AND cosing_ref_no IS DISTINCT FROM nullif(btrim(cosing_ref_no), '');

CREATE UNIQUE INDEX ingredients_cosing_ref_no_unique ON public.ingredients (btrim(cosing_ref_no))
WHERE nullif(btrim(cosing_ref_no), '') IS NOT NULL AND merged_into_id IS NULL;

CREATE FUNCTION public.glowly_check_cosing_ref_no(p_id uuid, p_ref text) RETURNS void
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
DECLARE v_ref text := nullif(btrim(p_ref), ''); v_existing_name text;
BEGIN
  IF v_ref IS NULL THEN RETURN; END IF;
  SELECT inci_name INTO v_existing_name FROM ingredients
    WHERE id IS DISTINCT FROM p_id AND merged_into_id IS NULL
      AND nullif(btrim(cosing_ref_no), '') IS NOT NULL AND btrim(cosing_ref_no) = v_ref;
  IF FOUND THEN
    RAISE EXCEPTION '%', format('CosIng ref %s already belongs to "%s". Merge these ingredients instead.', v_ref, v_existing_name) USING ERRCODE = '23505';
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.glowly_check_cosing_ref_no(uuid,text) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.glowly_normalize_cosing_ref_no() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  NEW.cosing_ref_no := nullif(btrim(NEW.cosing_ref_no), '');
  IF NEW.merged_into_id IS NULL THEN
    PERFORM glowly_check_cosing_ref_no(NEW.id, NEW.cosing_ref_no);
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.glowly_normalize_cosing_ref_no() FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER ingredients_normalize_cosing_ref_no BEFORE INSERT OR UPDATE ON public.ingredients
FOR EACH ROW EXECUTE FUNCTION public.glowly_normalize_cosing_ref_no();

CREATE OR REPLACE FUNCTION create_ingredient(p_inci_name text, p_cosing_ref_no text DEFAULT NULL, p_cas_no text DEFAULT NULL, p_ec_no text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_id uuid;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended(lower(btrim(p_inci_name)), 0));
  IF EXISTS (SELECT 1 FROM ingredients WHERE lower(inci_name) = lower(btrim(p_inci_name))) THEN RAISE EXCEPTION '%', format('Ingredient "%s" already exists', btrim(p_inci_name)) USING ERRCODE = '23505'; END IF;
  PERFORM glowly_check_cosing_ref_no(NULL, p_cosing_ref_no);
  INSERT INTO ingredients(inci_name, cosing_ref_no, cas_no, ec_no) VALUES (btrim(p_inci_name), nullif(btrim(p_cosing_ref_no), ''), nullif(btrim(p_cas_no), ''), nullif(btrim(p_ec_no), '')) RETURNING id INTO v_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', v_id, 'create', NULL, (SELECT to_jsonb(i) FROM ingredients i WHERE id = v_id), v_actor, NULL);
  RETURN v_id;
END;
$$;
REVOKE ALL ON FUNCTION public.create_ingredient(text,text,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_ingredient(text,text,text,text) TO authenticated;

CREATE OR REPLACE FUNCTION update_ingredient(p_id uuid, p_inci_name text, p_cosing_ref_no text DEFAULT NULL, p_cas_no text DEFAULT NULL, p_ec_no text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb;
BEGIN
  PERFORM glowly_active_ingredient(p_id);
  PERFORM pg_advisory_xact_lock(hashtextextended(lower(btrim(p_inci_name)), 0));
  IF EXISTS (SELECT 1 FROM ingredients WHERE id <> p_id AND lower(inci_name) = lower(btrim(p_inci_name))) THEN RAISE EXCEPTION '%', format('Ingredient "%s" already exists', btrim(p_inci_name)) USING ERRCODE = '23505'; END IF;
  SELECT to_jsonb(i) INTO STRICT v_before FROM ingredients i WHERE id = p_id;
  PERFORM glowly_check_cosing_ref_no(p_id, p_cosing_ref_no);
  UPDATE ingredients SET inci_name = btrim(p_inci_name), cosing_ref_no = nullif(btrim(p_cosing_ref_no), ''), cas_no = nullif(btrim(p_cas_no), ''), ec_no = nullif(btrim(p_ec_no), '') WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_id, 'update', v_before, (SELECT to_jsonb(i) FROM ingredients i WHERE id = p_id), v_actor, NULL);
END;
$$;
REVOKE ALL ON FUNCTION public.update_ingredient(uuid,text,text,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.update_ingredient(uuid,text,text,text,text) TO authenticated;

CREATE OR REPLACE FUNCTION verify_ingredient(p_id uuid, p_source_url text, p_inci_name text DEFAULT NULL,
  p_cosing_ref_no text DEFAULT NULL, p_automatic boolean DEFAULT false) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid; v_source uuid; i ingredients; v_ref text := nullif(btrim(p_cosing_ref_no), '');
BEGIN
  IF p_automatic THEN
    IF coalesce(auth.role(), '') <> 'service_role' THEN RAISE EXCEPTION 'worker authentication required' USING ERRCODE = '42501'; END IF;
    IF p_source_url IS NULL OR p_source_url !~ '^https://ec\.europa\.eu/growth/tools-databases/cosing/details/[0-9]+$'
      OR v_ref IS NULL OR p_source_url <> 'https://ec.europa.eu/growth/tools-databases/cosing/details/' || v_ref OR p_inci_name IS NULL THEN RAISE EXCEPTION 'official CosIng evidence required'; END IF;
  ELSE v_actor := require_glowly_curator();
  END IF;
  SELECT * INTO STRICT i FROM ingredients WHERE id = p_id FOR UPDATE;
  IF i.merged_into_id IS NOT NULL THEN RAISE EXCEPTION 'ingredient is merged'; END IF;
  IF p_automatic AND lower(btrim(i.inci_name)) <> lower(btrim(p_inci_name)) THEN RAISE EXCEPTION 'exact CosIng name required'; END IF;
  v_ref := nullif(btrim(coalesce(p_cosing_ref_no, i.cosing_ref_no)), '');
  PERFORM glowly_check_cosing_ref_no(p_id, v_ref);
  INSERT INTO sources(url) VALUES (p_source_url) ON CONFLICT (url) DO UPDATE SET url = excluded.url RETURNING id INTO v_source;
  INSERT INTO ingredient_sources VALUES (p_id, v_source, 'existence') ON CONFLICT DO NOTHING;
  UPDATE ingredients SET verified_at = now(), verified_by = v_actor, cosing_ref_no = v_ref,
    inci_name = coalesce(p_inci_name, inci_name) WHERE id = p_id;
  INSERT INTO ingredient_aliases(ingredient_id, alias, alias_normalized) VALUES (p_id, i.inci_name, inci_normalize(i.inci_name)) ON CONFLICT DO NOTHING;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor)
    VALUES ('ingredient', p_id, 'verify', to_jsonb(i), jsonb_build_object('source_url', p_source_url, 'automatic', p_automatic), v_actor);
END;
$$;

REVOKE ALL ON FUNCTION public.verify_ingredient(uuid,text,text,text,boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.verify_ingredient(uuid,text,text,text,boolean) TO service_role, authenticated;

CREATE OR REPLACE FUNCTION public.apply_cosing_verification(p_id uuid, p_record jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid; i ingredients; v_source uuid; v_ref text := nullif(btrim(p_record->>'substanceId'), '');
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
  IF nullif(btrim(i.cosing_ref_no), '') IS NOT NULL AND btrim(i.cosing_ref_no) <> v_ref THEN RAISE EXCEPTION 'CosIng reference mismatch'; END IF;
  PERFORM glowly_check_cosing_ref_no(p_id, v_ref);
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

REVOKE ALL ON FUNCTION public.apply_cosing_verification(uuid,jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.apply_cosing_verification(uuid,jsonb) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION merge_ingredient(p_source uuid, p_target uuid, p_reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); i ingredients; v_target_ref text;
BEGIN
  IF p_source = p_target OR coalesce(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'distinct ingredients and reason required'; END IF;
  PERFORM 1 FROM ingredients WHERE id IN (p_source, p_target) ORDER BY id FOR UPDATE;
  SELECT * INTO STRICT i FROM ingredients WHERE id = p_source;
  IF i.merged_into_id IS NOT NULL OR NOT EXISTS (SELECT 1 FROM ingredients WHERE id = p_target AND merged_into_id IS NULL) THEN RAISE EXCEPTION 'choose active ingredients'; END IF;
  DELETE FROM ingredient_interactions WHERE (ingredient_a_id = p_source AND ingredient_b_id = p_target) OR (ingredient_a_id = p_target AND ingredient_b_id = p_source);
  DELETE FROM ingredient_interactions s WHERE p_source IN (s.ingredient_a_id, s.ingredient_b_id) AND EXISTS (
    SELECT 1 FROM ingredient_interactions t WHERE t.ingredient_a_id = least(p_target, CASE WHEN s.ingredient_a_id = p_source THEN s.ingredient_b_id ELSE s.ingredient_a_id END)
      AND t.ingredient_b_id = greatest(p_target, CASE WHEN s.ingredient_a_id = p_source THEN s.ingredient_b_id ELSE s.ingredient_a_id END));
  UPDATE ingredient_interactions SET ingredient_a_id = least(p_target, CASE WHEN ingredient_a_id = p_source THEN ingredient_b_id ELSE ingredient_a_id END),
    ingredient_b_id = greatest(p_target, CASE WHEN ingredient_a_id = p_source THEN ingredient_b_id ELSE ingredient_a_id END) WHERE p_source IN (ingredient_a_id, ingredient_b_id);
  UPDATE product_ingredients SET ingredient_id = p_target WHERE ingredient_id = p_source;
  UPDATE submission_tokens SET ingredient_id = p_target WHERE ingredient_id = p_source;
  UPDATE submission_tokens SET suggested_ingredient_id = p_target WHERE suggested_ingredient_id = p_source;
  INSERT INTO ingredient_aliases(ingredient_id, alias, alias_normalized)
    SELECT p_target, alias, alias_normalized FROM ingredient_aliases WHERE ingredient_id = p_source ON CONFLICT DO NOTHING;
  DELETE FROM ingredient_aliases WHERE ingredient_id = p_source;
  INSERT INTO ingredient_aliases(ingredient_id, alias, alias_normalized) VALUES (p_target, i.inci_name, inci_normalize(i.inci_name)) ON CONFLICT DO NOTHING;
  SELECT nullif(btrim(cosing_ref_no), '') INTO v_target_ref FROM ingredients WHERE id = p_target;
  IF v_target_ref IS NULL AND nullif(btrim(i.cosing_ref_no), '') IS NOT NULL THEN
    UPDATE ingredients SET merged_into_id = p_target, cosing_ref_no = NULL WHERE id = p_source;
    PERFORM glowly_check_cosing_ref_no(p_target, i.cosing_ref_no);
    UPDATE ingredients SET cosing_ref_no = nullif(btrim(i.cosing_ref_no), '') WHERE id = p_target;
  ELSE
    UPDATE ingredients SET merged_into_id = p_target WHERE id = p_source;
  END IF;
  UPDATE ingredients SET merged_into_id = p_target WHERE merged_into_id = p_source;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_source, 'merge', to_jsonb(i), jsonb_build_object('merged_into_id', p_target), v_actor, p_reason);
END;
$$;

REVOKE ALL ON FUNCTION public.merge_ingredient(uuid,uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.merge_ingredient(uuid,uuid,text) TO authenticated;
