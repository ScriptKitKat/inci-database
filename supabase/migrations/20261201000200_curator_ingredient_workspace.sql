ALTER TABLE ingredients ADD COLUMN IF NOT EXISTS retired BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE ingredients ADD COLUMN IF NOT EXISTS retired_reason TEXT;
ALTER TABLE ingredients ADD COLUMN IF NOT EXISTS retired_at TIMESTAMPTZ;
CREATE INDEX IF NOT EXISTS ingredients_retired_idx ON ingredients(retired);
GRANT SELECT ON ingredient_writeups TO anon, authenticated;

DROP POLICY IF EXISTS public_read_ingredients ON ingredients;
CREATE POLICY public_read_ingredients ON ingredients FOR SELECT USING (NOT retired);
DROP POLICY IF EXISTS public_read_aliases ON ingredient_aliases;
CREATE POLICY public_read_aliases ON ingredient_aliases FOR SELECT USING (EXISTS (SELECT 1 FROM ingredients i WHERE i.id = ingredient_id AND NOT i.retired));
DROP POLICY IF EXISTS public_read_ingredient_information ON ingredient_information;
CREATE POLICY public_read_ingredient_information ON ingredient_information FOR SELECT USING (EXISTS (SELECT 1 FROM ingredients i WHERE i.id = ingredient_id AND NOT i.retired));
DROP POLICY IF EXISTS public_read_published_writeups ON ingredient_writeups;
CREATE POLICY public_read_published_writeups ON ingredient_writeups FOR SELECT USING (editorial_metadata ->> 'status' = 'published' AND EXISTS (SELECT 1 FROM ingredients i WHERE i.id = ingredient_id AND NOT i.retired));

CREATE OR REPLACE FUNCTION match_ingredient(input TEXT)
RETURNS TABLE (ingredient_id UUID, match_type TEXT, confidence REAL)
LANGUAGE plpgsql STABLE SET search_path = public, extensions AS $$
DECLARE
  norm TEXT := inci_normalize(input);
BEGIN
  RETURN QUERY
    SELECT i.id, 'canonical_exact'::TEXT, 1.0::REAL
    FROM ingredients i
    WHERE NOT i.retired AND i.normalized_name = norm
    LIMIT 1;
  IF FOUND THEN RETURN; END IF;

  RETURN QUERY
    SELECT a.ingredient_id, 'alias_exact'::TEXT, 0.98::REAL
    FROM ingredient_aliases a JOIN ingredients i ON i.id = a.ingredient_id
    WHERE NOT i.retired AND a.normalized_alias = norm
    LIMIT 1;
  IF FOUND THEN RETURN; END IF;

  RETURN QUERY
    SELECT m.ing_id, m.match_type, m.sim
    FROM (
      SELECT i.id           AS ing_id,
             'canonical_fuzzy'::TEXT AS match_type,
             similarity(i.normalized_name, norm) AS sim
      FROM ingredients i
      WHERE NOT i.retired AND similarity(i.normalized_name, norm) > 0.3
      UNION ALL
      SELECT a.ingredient_id AS ing_id,
             'alias_fuzzy'::TEXT AS match_type,
             similarity(a.normalized_alias, norm) AS sim
      FROM ingredient_aliases a JOIN ingredients i ON i.id = a.ingredient_id
      WHERE NOT i.retired AND similarity(a.normalized_alias, norm) > 0.3
    ) m
    ORDER BY m.sim DESC
    LIMIT 1;
END;
$$;

CREATE OR REPLACE FUNCTION public.match_ingredients_batch(inputs TEXT[])
RETURNS TABLE (input_token TEXT, ingredient_id UUID, match_type TEXT, confidence REAL)
LANGUAGE plpgsql STABLE
SET search_path = public
AS $$
BEGIN
  IF cardinality(inputs) > 50 THEN
    RAISE EXCEPTION 'match_ingredients_batch accepts at most 50 inputs' USING ERRCODE = '22023';
  END IF;

  RETURN QUERY
    SELECT requested.token, matched.ingredient_id, matched.match_type, matched.confidence
    FROM unnest(inputs) WITH ORDINALITY AS requested(token, ord)
    CROSS JOIN LATERAL public.match_ingredient(requested.token) AS matched
    WHERE public.inci_normalize(requested.token) <> ''
    ORDER BY requested.ord;
END;
$$;

CREATE OR REPLACE FUNCTION search_ingredients(input TEXT, result_limit INTEGER DEFAULT 12)
RETURNS TABLE (id UUID, inci_name TEXT, confidence REAL)
LANGUAGE sql STABLE SET search_path = public, extensions
AS $$
  SELECT i.id, i.inci_name, similarity(i.normalized_name, inci_normalize(input))::REAL FROM ingredients i
  WHERE NOT i.retired AND (i.normalized_name LIKE '%' || inci_normalize(input) || '%' OR similarity(i.normalized_name, inci_normalize(input)) > 0.3)
  ORDER BY similarity(i.normalized_name, inci_normalize(input)) DESC, i.normalized_name, i.id
  LIMIT greatest(1, least(coalesce(result_limit, 12), 25));
$$;
REVOKE EXECUTE ON FUNCTION match_ingredient(TEXT), match_ingredients_batch(TEXT[]), search_ingredients(TEXT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION match_ingredient(TEXT), match_ingredients_batch(TEXT[]), search_ingredients(TEXT, INTEGER) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION retire_ingredient(p_id UUID, p_reason TEXT, p_actor TEXT DEFAULT NULL)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_before JSONB;
  v_after JSONB;
  v_retired BOOLEAN;
BEGIN
  PERFORM assert_curator_or_service();
  PERFORM 1 FROM ingredients WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ingredient % not found', p_id; END IF;
  IF length(trim(coalesce(p_reason, ''))) < 10 THEN RAISE EXCEPTION 'retire reason must be at least 10 characters'; END IF;
  SELECT retired, jsonb_build_object('retired', retired, 'retired_reason', retired_reason, 'retired_at', retired_at)
    INTO v_retired, v_before FROM ingredients WHERE id = p_id;
  IF v_retired = true THEN RETURN; END IF;
  UPDATE ingredients SET retired = true, retired_reason = trim(p_reason), retired_at = now() WHERE id = p_id;
  SELECT jsonb_build_object('retired', retired, 'retired_reason', retired_reason, 'retired_at', retired_at) INTO v_after FROM ingredients WHERE id = p_id;
  INSERT INTO curator_audit(entity_type, entity_id, action, actor, before, after, reason)
    VALUES ('ingredient', p_id, 'retire', coalesce(p_actor, auth.uid()::text, 'service'), v_before, v_after, trim(p_reason));
END;
$$;

CREATE OR REPLACE FUNCTION restore_ingredient(p_id UUID, p_reason TEXT, p_actor TEXT DEFAULT NULL)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_before JSONB;
  v_after JSONB;
  v_retired BOOLEAN;
BEGIN
  PERFORM assert_curator_or_service();
  PERFORM 1 FROM ingredients WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ingredient % not found', p_id; END IF;
  IF length(trim(coalesce(p_reason, ''))) < 10 THEN RAISE EXCEPTION 'restore reason must be at least 10 characters'; END IF;
  SELECT retired, jsonb_build_object('retired', retired, 'retired_reason', retired_reason, 'retired_at', retired_at)
    INTO v_retired, v_before FROM ingredients WHERE id = p_id;
  IF v_retired = false THEN RETURN; END IF;
  UPDATE ingredients SET retired = false, retired_reason = NULL, retired_at = NULL WHERE id = p_id;
  SELECT jsonb_build_object('retired', retired, 'retired_reason', retired_reason, 'retired_at', retired_at) INTO v_after FROM ingredients WHERE id = p_id;
  INSERT INTO curator_audit(entity_type, entity_id, action, actor, before, after, reason)
    VALUES ('ingredient', p_id, 'restore', coalesce(p_actor, auth.uid()::text, 'service'), v_before, v_after, trim(p_reason));
END;
$$;

CREATE OR REPLACE FUNCTION update_ingredient_information(p_id UUID, p_rating ingredient_rating, p_functions TEXT[], p_actor TEXT DEFAULT NULL)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_before JSONB;
  v_after JSONB;
  v_functions TEXT[] := coalesce(p_functions, '{}');
BEGIN
  PERFORM assert_curator_or_service();
  PERFORM 1 FROM ingredients WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ingredient % not found', p_id; END IF;
  IF NOT ingredient_functions_are_valid(v_functions)
    OR cardinality(v_functions) <> (SELECT count(DISTINCT f) FROM unnest(v_functions) f)
    OR EXISTS (SELECT 1 FROM unnest(v_functions) f WHERE f IS NULL OR trim(f) = '') THEN
    RAISE EXCEPTION 'invalid ingredient functions';
  END IF;
  SELECT jsonb_build_object('rating', rating, 'functions', functions) INTO v_before FROM ingredient_information WHERE ingredient_id = p_id;
  v_after := jsonb_build_object('rating', p_rating, 'functions', v_functions);
  IF coalesce(v_before, jsonb_build_object('rating', NULL, 'functions', '[]'::jsonb)) = v_after THEN RETURN; END IF;
  INSERT INTO ingredient_information(ingredient_id, rating, functions) VALUES (p_id, p_rating, v_functions)
    ON CONFLICT (ingredient_id) DO UPDATE SET rating = excluded.rating, functions = excluded.functions;
  INSERT INTO curator_audit(entity_type, entity_id, action, actor, before, after, reason)
    VALUES ('ingredient', p_id, 'update_information', coalesce(p_actor, auth.uid()::text, 'service'), coalesce(v_before, '{}'::jsonb), v_after, NULL);
END;
$$;

CREATE OR REPLACE FUNCTION update_ingredient_writeup(p_id UUID, p_quick_facts TEXT[], p_summary TEXT, p_details TEXT, p_actor TEXT DEFAULT NULL)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_before JSONB;
  v_after JSONB;
  v_facts TEXT[] := ARRAY(SELECT trim(f) FROM unnest(p_quick_facts) f WHERE nullif(trim(f), '') IS NOT NULL);
  v_summary TEXT := nullif(trim(p_summary), '');
  v_details TEXT := nullif(trim(p_details), '');
BEGIN
  PERFORM assert_curator_or_service();
  PERFORM 1 FROM ingredients WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ingredient % not found', p_id; END IF;
  IF cardinality(v_facts) > 10 OR cardinality(v_facts) <> (SELECT count(DISTINCT f) FROM unnest(v_facts) f)
    OR EXISTS (SELECT 1 FROM unnest(v_facts) f WHERE length(f) > 500)
    OR length(v_summary) > 2000 OR length(v_details) > 10000 THEN RAISE EXCEPTION 'invalid ingredient writeup fields'; END IF;
  SELECT jsonb_build_object('quick_facts', quick_facts, 'summary', summary, 'details', details) INTO v_before FROM ingredient_writeups WHERE ingredient_id = p_id;
  v_after := jsonb_build_object('quick_facts', v_facts, 'summary', v_summary, 'details', v_details);
  IF coalesce(v_before, jsonb_build_object('quick_facts', '[]'::jsonb, 'summary', NULL, 'details', NULL)) = v_after THEN RETURN; END IF;
  INSERT INTO ingredient_writeups(ingredient_id, quick_facts, summary, details) VALUES (p_id, v_facts, v_summary, v_details)
    ON CONFLICT (ingredient_id) DO UPDATE SET quick_facts = excluded.quick_facts, summary = excluded.summary, details = excluded.details;
  INSERT INTO curator_audit(entity_type, entity_id, action, actor, before, after, reason)
    VALUES ('ingredient', p_id, 'update_writeup', coalesce(p_actor, auth.uid()::text, 'service'), coalesce(v_before, '{}'::jsonb), v_after, NULL);
END;
$$;

CREATE OR REPLACE FUNCTION add_ingredient_alias(p_id UUID, p_alias TEXT, p_alias_type alias_type DEFAULT 'synonym', p_language TEXT DEFAULT 'en', p_actor TEXT DEFAULT NULL)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_alias TEXT := trim(coalesce(p_alias, ''));
  v_language TEXT := coalesce(nullif(trim(p_language), ''), 'en');
  v_after JSONB;
BEGIN
  PERFORM assert_curator_or_service();
  PERFORM 1 FROM ingredients WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ingredient % not found', p_id; END IF;
  IF v_alias = '' THEN RAISE EXCEPTION 'alias must not be blank'; END IF;
  IF EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = 'ingredient_aliases'::regclass AND attname = 'normalized_alias' AND attgenerated <> '') THEN
    INSERT INTO ingredient_aliases(ingredient_id, alias, alias_type, language)
      VALUES (p_id, v_alias, coalesce(p_alias_type, 'synonym'), v_language)
      ON CONFLICT (ingredient_id, alias, language) DO NOTHING
      RETURNING jsonb_build_object('alias', alias, 'alias_type', alias_type, 'language', language) INTO v_after;
  ELSE
    INSERT INTO ingredient_aliases(ingredient_id, alias, normalized_alias, alias_type, language)
      VALUES (p_id, v_alias, inci_normalize(v_alias), coalesce(p_alias_type, 'synonym'), v_language)
      ON CONFLICT (ingredient_id, alias, language) DO NOTHING
      RETURNING jsonb_build_object('alias', alias, 'alias_type', alias_type, 'language', language) INTO v_after;
  END IF;
  IF NOT FOUND THEN RETURN; END IF;
  INSERT INTO curator_audit(entity_type, entity_id, action, actor, before, after, reason)
    VALUES ('ingredient', p_id, 'add_alias', coalesce(p_actor, auth.uid()::text, 'service'), '{}'::jsonb, v_after, NULL);
END;
$$;

CREATE OR REPLACE FUNCTION remove_ingredient_alias(p_id UUID, p_alias TEXT, p_language TEXT DEFAULT 'en', p_actor TEXT DEFAULT NULL)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_before JSONB;
BEGIN
  PERFORM assert_curator_or_service();
  PERFORM 1 FROM ingredients WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ingredient % not found', p_id; END IF;
  DELETE FROM ingredient_aliases WHERE ingredient_id = p_id AND alias = trim(p_alias)
    AND language = coalesce(nullif(trim(p_language), ''), 'en')
    RETURNING jsonb_build_object('alias', alias, 'alias_type', alias_type, 'language', language) INTO v_before;
  IF NOT FOUND THEN RETURN; END IF;
  INSERT INTO curator_audit(entity_type, entity_id, action, actor, before, after, reason)
    VALUES ('ingredient', p_id, 'remove_alias', coalesce(p_actor, auth.uid()::text, 'service'), v_before, '{}'::jsonb, NULL);
END;
$$;

DROP FUNCTION IF EXISTS rename_ingredient(UUID, TEXT, TEXT, TEXT);
DROP FUNCTION IF EXISTS rename_ingredient(UUID, TEXT, TEXT, TEXT, BOOLEAN);

CREATE FUNCTION rename_ingredient(p_id UUID, p_inci_name TEXT, p_slug TEXT DEFAULT NULL, p_actor TEXT DEFAULT NULL, p_keep_previous_name BOOLEAN DEFAULT NULL)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_ingredient ingredients%ROWTYPE;
  v_name TEXT := trim(coalesce(p_inci_name, ''));
  v_slug TEXT := nullif(trim(p_slug), '');
  v_base TEXT;
  v_attempt INTEGER := 0;
  v_constraint TEXT;
BEGIN
  PERFORM assert_curator_or_service();
  PERFORM 1 FROM ingredients WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ingredient % not found', p_id; END IF;
  SELECT * INTO v_ingredient FROM ingredients WHERE id = p_id;
  IF v_name = '' THEN RAISE EXCEPTION 'INCI name must not be blank'; END IF;
  IF EXISTS (SELECT 1 FROM ingredients WHERE id <> p_id AND (inci_name = v_name OR normalized_name = inci_normalize(v_name))) THEN
    RAISE EXCEPTION 'another ingredient already has this INCI name or normalized name';
  END IF;
  IF v_ingredient.inci_name <> v_name AND p_keep_previous_name IS NULL THEN
    RAISE EXCEPTION 'choose whether to keep the previous INCI name as an alias';
  END IF;
  IF v_slug IS NULL THEN
    v_base := coalesce(nullif(trim(both '-' FROM regexp_replace(lower(v_name), '[^a-z0-9]+', '-', 'g')), ''), 'ingredient');
    v_slug := v_base;
  END IF;
  LOOP
    BEGIN
      IF v_ingredient.inci_name = v_name AND v_ingredient.slug = v_slug THEN RETURN; END IF;
      UPDATE ingredients SET inci_name = v_name, slug = v_slug WHERE id = p_id;
      EXIT;
    EXCEPTION WHEN unique_violation THEN
      GET STACKED DIAGNOSTICS v_constraint = CONSTRAINT_NAME;
      IF v_constraint NOT IN ('ingredients_slug_key', 'idx_ingredients_slug') THEN
        RAISE EXCEPTION 'another ingredient already has this INCI name or normalized name';
      END IF;
      IF v_base IS NULL THEN RAISE EXCEPTION 'another ingredient already has this slug'; END IF;
      v_attempt := v_attempt + 1;
      v_slug := v_base || '-' || left(p_id::text, least(4 + v_attempt * 4, 36))
        || CASE WHEN v_attempt > 8 THEN '-' || v_attempt::text ELSE '' END;
    END;
  END LOOP;
  IF v_ingredient.inci_name <> v_name AND p_keep_previous_name THEN
    PERFORM add_ingredient_alias(p_id, v_ingredient.inci_name, 'inci', 'en', p_actor);
  END IF;
  INSERT INTO curator_audit(entity_type, entity_id, action, actor, before, after, reason)
    VALUES ('ingredient', p_id, 'rename', coalesce(p_actor, auth.uid()::text, 'service'), jsonb_build_object('inci_name', v_ingredient.inci_name, 'slug', v_ingredient.slug), jsonb_build_object('inci_name', v_name, 'slug', v_slug, 'keep_previous_name', CASE WHEN v_ingredient.inci_name <> v_name THEN p_keep_previous_name ELSE NULL END), NULL);
END;
$$;

REVOKE EXECUTE ON FUNCTION retire_ingredient(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION retire_ingredient(UUID, TEXT, TEXT) TO service_role, authenticated;

REVOKE EXECUTE ON FUNCTION restore_ingredient(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION restore_ingredient(UUID, TEXT, TEXT) TO service_role, authenticated;

REVOKE EXECUTE ON FUNCTION update_ingredient_information(UUID, ingredient_rating, TEXT[], TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION update_ingredient_information(UUID, ingredient_rating, TEXT[], TEXT) TO service_role, authenticated;

REVOKE EXECUTE ON FUNCTION update_ingredient_writeup(UUID, TEXT[], TEXT, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION update_ingredient_writeup(UUID, TEXT[], TEXT, TEXT, TEXT) TO service_role, authenticated;

REVOKE EXECUTE ON FUNCTION add_ingredient_alias(UUID, TEXT, alias_type, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION add_ingredient_alias(UUID, TEXT, alias_type, TEXT, TEXT) TO service_role, authenticated;

REVOKE EXECUTE ON FUNCTION remove_ingredient_alias(UUID, TEXT, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION remove_ingredient_alias(UUID, TEXT, TEXT, TEXT) TO service_role, authenticated;

REVOKE EXECUTE ON FUNCTION rename_ingredient(UUID, TEXT, TEXT, TEXT, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION rename_ingredient(UUID, TEXT, TEXT, TEXT, BOOLEAN) TO service_role, authenticated;

NOTIFY pgrst, 'reload schema';
