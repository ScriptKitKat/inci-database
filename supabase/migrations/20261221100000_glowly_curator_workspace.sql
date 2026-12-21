ALTER TABLE product_formulas ALTER COLUMN submission_id DROP NOT NULL;

CREATE FUNCTION glowly_source(p_url text, p_title text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_id uuid;
BEGIN
  INSERT INTO sources(url, title) VALUES (btrim(p_url), nullif(btrim(p_title), ''))
    ON CONFLICT (url) DO UPDATE SET title = coalesce(excluded.title, sources.title) RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

CREATE FUNCTION glowly_active_ingredient(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); 
BEGIN
  PERFORM 1 FROM ingredients WHERE id = p_id AND merged_into_id IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'active ingredient required'; END IF;
END;
$$;

CREATE FUNCTION create_brand(p_name text, p_website text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_id uuid;
BEGIN
  INSERT INTO brands(name, website) VALUES (btrim(p_name), nullif(btrim(p_website), ''))
    ON CONFLICT (lower(name)) DO UPDATE SET name = brands.name RETURNING id INTO v_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('brand', v_id, 'create', NULL, (SELECT to_jsonb(b) FROM brands b WHERE id = v_id), v_actor, NULL);
  RETURN v_id;
END;
$$;

CREATE FUNCTION update_brand(p_id uuid, p_name text, p_website text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb;
BEGIN
  SELECT to_jsonb(b) INTO STRICT v_before FROM brands b WHERE id = p_id FOR UPDATE;
  UPDATE brands SET name = btrim(p_name), website = nullif(btrim(p_website), '') WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('brand', p_id, 'update', v_before, (SELECT to_jsonb(b) FROM brands b WHERE id = p_id), v_actor, NULL);
END;
$$;

CREATE FUNCTION glowly_formula_items(p_formula_id uuid, p_items jsonb, p_auto_link boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); item jsonb; v_id uuid;
BEGIN
  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'at least one formula item required';
  END IF;
  DELETE FROM product_ingredients WHERE formula_id = p_formula_id;
  FOR item IN SELECT value FROM jsonb_array_elements(p_items) LOOP
    v_id := (item->>'ingredient_id')::uuid;
    IF v_id IS NULL AND p_auto_link THEN
      SELECT id INTO v_id FROM ingredients i WHERE merged_into_id IS NULL AND
        (inci_normalize(inci_name) = inci_normalize(item->>'raw_text') OR EXISTS (
          SELECT 1 FROM ingredient_aliases a WHERE a.ingredient_id = i.id AND a.alias_normalized = inci_normalize(item->>'raw_text')))
        GROUP BY id HAVING (SELECT count(DISTINCT candidate.id) FROM ingredients candidate WHERE candidate.merged_into_id IS NULL AND
          (inci_normalize(candidate.inci_name) = inci_normalize(item->>'raw_text') OR EXISTS (
            SELECT 1 FROM ingredient_aliases a WHERE a.ingredient_id = candidate.id AND a.alias_normalized = inci_normalize(item->>'raw_text')))) = 1;
    END IF;
    IF v_id IS NOT NULL THEN PERFORM glowly_active_ingredient(v_id); END IF;
    INSERT INTO product_ingredients(formula_id, position, raw_text, ingredient_id, is_optional)
      VALUES (p_formula_id, (item->>'position')::int, btrim(item->>'raw_text'), v_id, coalesce((item->>'is_optional')::boolean, false));
  END LOOP;
END;
$$;

CREATE FUNCTION create_product_manual(p_brand_id uuid, p_name text, p_barcode text, p_items jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_id uuid; v_formula uuid;
BEGIN
  INSERT INTO products(brand_id, name, barcode) VALUES (p_brand_id, btrim(p_name), nullif(btrim(p_barcode), '')) RETURNING id INTO v_id;
  INSERT INTO product_formulas(product_id, version, is_current, submission_id, approved_by, approved_at)
    VALUES (v_id, 1, true, NULL, v_actor, now()) RETURNING id INTO v_formula;
  PERFORM glowly_formula_items(v_formula, p_items, true);
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('product', v_id, 'create_manual', NULL, jsonb_build_object('product', (SELECT to_jsonb(p) FROM products p WHERE id = v_id), 'formula_id', v_formula, 'items', (SELECT jsonb_agg(to_jsonb(pi) ORDER BY position) FROM product_ingredients pi WHERE formula_id = v_formula)), v_actor, NULL);
  RETURN v_id;
END;
$$;

CREATE FUNCTION update_product(p_id uuid, p_brand_id uuid, p_name text, p_barcode text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb;
BEGIN
  SELECT to_jsonb(p) INTO STRICT v_before FROM products p WHERE id = p_id FOR UPDATE;
  UPDATE products SET brand_id = p_brand_id, name = btrim(p_name), barcode = nullif(btrim(p_barcode), '') WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('product', p_id, 'update', v_before, (SELECT to_jsonb(p) FROM products p WHERE id = p_id), v_actor, NULL);
END;
$$;

CREATE FUNCTION update_formula_ingredients(p_formula_id uuid, p_items jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb; v_product uuid;
BEGIN
  SELECT product_id INTO STRICT v_product FROM product_formulas WHERE id = p_formula_id;
  PERFORM 1 FROM products WHERE id = v_product FOR UPDATE;
  PERFORM 1 FROM product_formulas WHERE id = p_formula_id AND is_current FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'only current formulas are editable'; END IF;
  SELECT jsonb_agg(to_jsonb(pi) ORDER BY position) INTO v_before FROM product_ingredients pi WHERE formula_id = p_formula_id;
  PERFORM glowly_formula_items(p_formula_id, p_items, false);
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('product', v_product, 'edit_formula', v_before, jsonb_build_object('formula_id', p_formula_id, 'items', (SELECT jsonb_agg(to_jsonb(pi) ORDER BY position) FROM product_ingredients pi WHERE formula_id = p_formula_id)), v_actor, NULL);
END;
$$;

CREATE FUNCTION create_ingredient(p_inci_name text, p_cosing_ref_no text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_id uuid;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended(lower(btrim(p_inci_name)), 0));
  IF EXISTS (SELECT 1 FROM ingredients WHERE lower(inci_name) = lower(btrim(p_inci_name))) THEN RAISE EXCEPTION 'ingredient already exists' USING ERRCODE = '23505'; END IF;
  INSERT INTO ingredients(inci_name, cosing_ref_no) VALUES (btrim(p_inci_name), nullif(btrim(p_cosing_ref_no), '')) RETURNING id INTO v_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', v_id, 'create', NULL, (SELECT to_jsonb(i) FROM ingredients i WHERE id = v_id), v_actor, NULL);
  RETURN v_id;
END;
$$;

CREATE FUNCTION update_ingredient(p_id uuid, p_inci_name text, p_cosing_ref_no text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb;
BEGIN
  PERFORM glowly_active_ingredient(p_id);
  PERFORM pg_advisory_xact_lock(hashtextextended(lower(btrim(p_inci_name)), 0));
  IF EXISTS (SELECT 1 FROM ingredients WHERE id <> p_id AND lower(inci_name) = lower(btrim(p_inci_name))) THEN RAISE EXCEPTION 'ingredient already exists' USING ERRCODE = '23505'; END IF;
  SELECT to_jsonb(i) INTO STRICT v_before FROM ingredients i WHERE id = p_id;
  UPDATE ingredients SET inci_name = btrim(p_inci_name), cosing_ref_no = nullif(btrim(p_cosing_ref_no), '') WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_id, 'update', v_before, (SELECT to_jsonb(i) FROM ingredients i WHERE id = p_id), v_actor, NULL);
END;
$$;

CREATE FUNCTION unverify_ingredient(p_id uuid, p_reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb;
BEGIN
  PERFORM glowly_active_ingredient(p_id);
  IF coalesce(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'reason required'; END IF;
  IF EXISTS (SELECT 1 FROM ingredient_profiles WHERE ingredient_id = p_id) THEN RAISE EXCEPTION 'remove the profile before unverifying'; END IF;
  SELECT to_jsonb(i) INTO STRICT v_before FROM ingredients i WHERE id = p_id;
  UPDATE ingredients SET verified_by = NULL, verified_at = NULL WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_id, 'unverify', v_before, (SELECT to_jsonb(i) FROM ingredients i WHERE id = p_id), v_actor, p_reason);
END;
$$;

CREATE FUNCTION add_ingredient_alias(p_ingredient_id uuid, p_alias text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_id uuid;
BEGIN
  PERFORM glowly_active_ingredient(p_ingredient_id);
  INSERT INTO ingredient_aliases(ingredient_id, alias, alias_normalized) VALUES (p_ingredient_id, btrim(p_alias), inci_normalize(p_alias))
    ON CONFLICT (alias_normalized, ingredient_id) DO UPDATE SET alias = excluded.alias RETURNING id INTO v_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_ingredient_id, 'add_alias', NULL, (SELECT to_jsonb(a) FROM ingredient_aliases a WHERE id = v_id), v_actor, NULL);
  RETURN v_id;
END;
$$;

CREATE FUNCTION remove_ingredient_alias(p_alias_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); a ingredient_aliases;
BEGIN
  SELECT * INTO STRICT a FROM ingredient_aliases WHERE id = p_alias_id;
  PERFORM glowly_active_ingredient(a.ingredient_id);
  DELETE FROM ingredient_aliases WHERE id = p_alias_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', a.ingredient_id, 'remove_alias', to_jsonb(a), NULL, v_actor, NULL);
END;
$$;

CREATE FUNCTION upsert_ingredient_profile(p_ingredient_id uuid, p_rating text, p_summary text, p_source_url text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb; v_source uuid;
BEGIN
  PERFORM glowly_active_ingredient(p_ingredient_id);
  SELECT to_jsonb(p) INTO v_before FROM ingredient_profiles p WHERE ingredient_id = p_ingredient_id;
  v_source := glowly_source(p_source_url);
  INSERT INTO ingredient_profiles(ingredient_id, rating, summary, source_id, reviewed_by, reviewed_at)
    VALUES (p_ingredient_id, p_rating, btrim(p_summary), v_source, v_actor, now())
    ON CONFLICT (ingredient_id) DO UPDATE SET rating = excluded.rating, summary = excluded.summary, source_id = excluded.source_id, reviewed_by = excluded.reviewed_by, reviewed_at = excluded.reviewed_at;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_ingredient_id, 'upsert_profile', v_before, (SELECT to_jsonb(p) FROM ingredient_profiles p WHERE ingredient_id = p_ingredient_id), v_actor, NULL);
END;
$$;

CREATE FUNCTION delete_ingredient_profile(p_ingredient_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb;
BEGIN
  PERFORM glowly_active_ingredient(p_ingredient_id);
  DELETE FROM ingredient_profiles WHERE ingredient_id = p_ingredient_id RETURNING to_jsonb(ingredient_profiles) INTO v_before;
  IF NOT FOUND THEN RAISE EXCEPTION 'profile not found'; END IF;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_ingredient_id, 'delete_profile', v_before, NULL, v_actor, NULL);
END;
$$;

CREATE FUNCTION set_ingredient_functions(p_ingredient_id uuid, p_function_ids uuid[], p_source_url text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb; v_source uuid;
BEGIN
  PERFORM glowly_active_ingredient(p_ingredient_id);
  IF p_function_ids IS NULL OR EXISTS (SELECT 1 FROM unnest(p_function_ids) requested(id) WHERE requested.id IS NULL OR NOT EXISTS (SELECT 1 FROM functions t WHERE t.id = requested.id)) THEN RAISE EXCEPTION 'controlled functions required'; END IF;
  SELECT jsonb_agg(to_jsonb(a)) INTO v_before FROM ingredient_functions a WHERE ingredient_id = p_ingredient_id;
  v_source := glowly_source(p_source_url);
  DELETE FROM ingredient_functions WHERE ingredient_id = p_ingredient_id;
  INSERT INTO ingredient_functions(ingredient_id, function_id, source_id) SELECT p_ingredient_id, id, v_source FROM (SELECT DISTINCT unnest(p_function_ids) AS id) t;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_ingredient_id, 'set_functions', v_before, (SELECT jsonb_agg(to_jsonb(a)) FROM ingredient_functions a WHERE ingredient_id = p_ingredient_id), v_actor, NULL);
END;
$$;

CREATE FUNCTION set_ingredient_tags(p_ingredient_id uuid, p_tag_ids uuid[], p_source_url text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb; v_source uuid;
BEGIN
  PERFORM glowly_active_ingredient(p_ingredient_id);
  IF p_tag_ids IS NULL OR EXISTS (SELECT 1 FROM unnest(p_tag_ids) requested(id) WHERE requested.id IS NULL OR NOT EXISTS (SELECT 1 FROM tags t WHERE t.id = requested.id)) THEN RAISE EXCEPTION 'controlled tags required'; END IF;
  SELECT jsonb_agg(to_jsonb(a)) INTO v_before FROM ingredient_tags a WHERE ingredient_id = p_ingredient_id;
  v_source := glowly_source(p_source_url);
  DELETE FROM ingredient_tags WHERE ingredient_id = p_ingredient_id;
  INSERT INTO ingredient_tags(ingredient_id, tag_id, source_id) SELECT p_ingredient_id, id, v_source FROM (SELECT DISTINCT unnest(p_tag_ids) AS id) t;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_ingredient_id, 'set_tags', v_before, (SELECT jsonb_agg(to_jsonb(a)) FROM ingredient_tags a WHERE ingredient_id = p_ingredient_id), v_actor, NULL);
END;
$$;

CREATE FUNCTION upsert_ingredient_note(p_id uuid, p_ingredient_id uuid, p_kind text, p_body text, p_sort_order int, p_source_url text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb; v_source uuid; v_id uuid;
BEGIN
  PERFORM glowly_active_ingredient(p_ingredient_id);
  IF p_id IS NOT NULL THEN
    SELECT to_jsonb(r) INTO STRICT v_before FROM ingredient_notes r WHERE id = p_id AND ingredient_id = p_ingredient_id FOR UPDATE;
  END IF;
  v_source := glowly_source(p_source_url);
  INSERT INTO ingredient_notes(id, ingredient_id, kind, body, sort_order, source_id) VALUES (coalesce(p_id, gen_random_uuid()), p_ingredient_id, p_kind, p_body, p_sort_order, v_source)
    ON CONFLICT (id) DO UPDATE SET kind = excluded.kind, body = excluded.body, sort_order = excluded.sort_order, source_id = excluded.source_id RETURNING id INTO v_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_ingredient_id, 'upsert_note', v_before, (SELECT to_jsonb(r) FROM ingredient_notes r WHERE id = v_id), v_actor, NULL);
  RETURN v_id;
END;
$$;

CREATE FUNCTION delete_ingredient_note(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); r ingredient_notes;
BEGIN
  SELECT * INTO STRICT r FROM ingredient_notes WHERE id = p_id;
  PERFORM glowly_active_ingredient(r.ingredient_id);
  DELETE FROM ingredient_notes WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', r.ingredient_id, 'delete_note', to_jsonb(r), NULL, v_actor, NULL);
END;
$$;

CREATE FUNCTION upsert_ingredient_warning(p_id uuid, p_ingredient_id uuid, p_kind text, p_scope text, p_severity text, p_message text, p_source_url text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb; v_source uuid; v_id uuid;
BEGIN
  PERFORM glowly_active_ingredient(p_ingredient_id);
  IF p_id IS NOT NULL THEN
    SELECT to_jsonb(r) INTO STRICT v_before FROM ingredient_warnings r WHERE id = p_id AND ingredient_id = p_ingredient_id FOR UPDATE;
  END IF;
  v_source := glowly_source(p_source_url);
  INSERT INTO ingredient_warnings(id, ingredient_id, kind, scope, severity, message, source_id) VALUES (coalesce(p_id, gen_random_uuid()), p_ingredient_id, p_kind, p_scope, p_severity, p_message, v_source)
    ON CONFLICT (id) DO UPDATE SET kind = excluded.kind, scope = excluded.scope, severity = excluded.severity, message = excluded.message, source_id = excluded.source_id RETURNING id INTO v_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_ingredient_id, 'upsert_warning', v_before, (SELECT to_jsonb(r) FROM ingredient_warnings r WHERE id = v_id), v_actor, NULL);
  RETURN v_id;
END;
$$;

CREATE FUNCTION delete_ingredient_warning(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); r ingredient_warnings;
BEGIN
  SELECT * INTO STRICT r FROM ingredient_warnings WHERE id = p_id;
  PERFORM glowly_active_ingredient(r.ingredient_id);
  DELETE FROM ingredient_warnings WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', r.ingredient_id, 'delete_warning', to_jsonb(r), NULL, v_actor, NULL);
END;
$$;

CREATE FUNCTION upsert_ingredient_regulation(p_id uuid, p_ingredient_id uuid, p_authority text, p_status text, p_annex_ref text, p_max_concentration text, p_conditions text, p_source_url text, p_checked_at date) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb; v_source uuid; v_id uuid;
BEGIN
  PERFORM glowly_active_ingredient(p_ingredient_id);
  IF p_id IS NOT NULL THEN
    SELECT to_jsonb(r) INTO STRICT v_before FROM ingredient_regulations r WHERE id = p_id AND ingredient_id = p_ingredient_id FOR UPDATE;
  END IF;
  v_source := glowly_source(p_source_url);
  INSERT INTO ingredient_regulations(id, ingredient_id, authority, status, annex_ref, max_concentration, conditions, source_id, checked_at) VALUES (coalesce(p_id, gen_random_uuid()), p_ingredient_id, p_authority, p_status, p_annex_ref, p_max_concentration, p_conditions, v_source, p_checked_at)
    ON CONFLICT (id) DO UPDATE SET authority = excluded.authority, status = excluded.status, annex_ref = excluded.annex_ref, max_concentration = excluded.max_concentration, conditions = excluded.conditions, source_id = excluded.source_id, checked_at = excluded.checked_at RETURNING id INTO v_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_ingredient_id, 'upsert_regulation', v_before, (SELECT to_jsonb(r) FROM ingredient_regulations r WHERE id = v_id), v_actor, NULL);
  RETURN v_id;
END;
$$;

CREATE FUNCTION delete_ingredient_regulation(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); r ingredient_regulations;
BEGIN
  SELECT * INTO STRICT r FROM ingredient_regulations WHERE id = p_id;
  PERFORM glowly_active_ingredient(r.ingredient_id);
  DELETE FROM ingredient_regulations WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', r.ingredient_id, 'delete_regulation', to_jsonb(r), NULL, v_actor, NULL);
END;
$$;

CREATE FUNCTION add_ingredient_source(p_ingredient_id uuid, p_url text, p_title text, p_supports text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_source uuid;
BEGIN
  PERFORM glowly_active_ingredient(p_ingredient_id);
  v_source := glowly_source(p_url, p_title);
  INSERT INTO ingredient_sources VALUES (p_ingredient_id, v_source, p_supports) ON CONFLICT DO NOTHING;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_ingredient_id, 'add_source', NULL, jsonb_build_object('source_id', v_source, 'supports', p_supports), v_actor, NULL);
  RETURN v_source;
END;
$$;

CREATE FUNCTION remove_ingredient_source(p_ingredient_id uuid, p_source_id uuid, p_supports text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb;
BEGIN
  PERFORM glowly_active_ingredient(p_ingredient_id);
  DELETE FROM ingredient_sources WHERE ingredient_id = p_ingredient_id AND source_id = p_source_id AND supports = p_supports RETURNING to_jsonb(ingredient_sources) INTO v_before;
  IF NOT FOUND THEN RAISE EXCEPTION 'source assignment not found'; END IF;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_ingredient_id, 'remove_source', v_before, NULL, v_actor, NULL);
END;
$$;

CREATE FUNCTION upsert_tag(p_type text, p_label text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_id uuid;
BEGIN
  INSERT INTO tags(type, label) VALUES (p_type, btrim(p_label)) ON CONFLICT (type, label) DO UPDATE SET label = excluded.label RETURNING id INTO v_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('tag', v_id, 'upsert', NULL, (SELECT to_jsonb(t) FROM tags t WHERE id = v_id), v_actor, NULL);
  RETURN v_id;
END;
$$;

CREATE FUNCTION upsert_function(p_code text, p_label text, p_description text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_id uuid; v_before jsonb;
BEGIN
  SELECT to_jsonb(f) INTO v_before FROM functions f WHERE code = btrim(p_code);
  INSERT INTO functions(code, label, description) VALUES (btrim(p_code), btrim(p_label), p_description)
    ON CONFLICT (code) DO UPDATE SET label = excluded.label, description = excluded.description RETURNING id INTO v_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('function', v_id, 'upsert', v_before, (SELECT to_jsonb(f) FROM functions f WHERE id = v_id), v_actor, NULL);
  RETURN v_id;
END;
$$;

CREATE FUNCTION rename_tag(p_id uuid, p_label text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb;
BEGIN
  SELECT to_jsonb(t) INTO STRICT v_before FROM tags t WHERE id = p_id FOR UPDATE;
  UPDATE tags SET label = btrim(p_label) WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('tag', p_id, 'rename', v_before, (SELECT to_jsonb(t) FROM tags t WHERE id = p_id), v_actor, NULL);
END;
$$;

CREATE FUNCTION rename_function(p_id uuid, p_label text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb;
BEGIN
  SELECT to_jsonb(t) INTO STRICT v_before FROM functions t WHERE id = p_id FOR UPDATE;
  UPDATE functions SET label = btrim(p_label) WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('function', p_id, 'rename', v_before, (SELECT to_jsonb(t) FROM functions t WHERE id = p_id), v_actor, NULL);
END;
$$;

CREATE FUNCTION retry_submission_job(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb;
BEGIN
  PERFORM 1 FROM submissions WHERE id = p_id AND status = 'pending' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'only pending submissions can be retried'; END IF;
  SELECT to_jsonb(j) INTO STRICT v_before FROM submission_jobs j WHERE submission_id = p_id AND (last_error IS NOT NULL OR attempts >= 3) FOR UPDATE;
  UPDATE submission_jobs SET attempts = 0, last_error = NULL, locked_at = NULL, llm_batch_id = NULL WHERE submission_id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('submission', p_id, 'retry_job', v_before, (SELECT to_jsonb(j) FROM submission_jobs j WHERE submission_id = p_id), v_actor, NULL);
END;
$$;

DROP FUNCTION approve_submission(uuid,jsonb,uuid,uuid,text);

CREATE FUNCTION approve_submission(p_id uuid, p_tokens jsonb, p_brand_id uuid DEFAULT NULL, p_product_id uuid DEFAULT NULL,
  p_reason text DEFAULT NULL, p_brand_name text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); s submissions; v_brand uuid; v_product uuid; v_formula uuid;
  v_version int; t jsonb; tok submission_tokens; v_ingredient uuid; v_name text; p record;
BEGIN
  IF p_brand_id IS NOT NULL AND p_brand_name IS NOT NULL THEN RAISE EXCEPTION 'choose brand id or brand name, not both'; END IF;
  IF p_brand_name IS NOT NULL AND btrim(p_brand_name) = '' THEN RAISE EXCEPTION 'brand name required'; END IF;
  SELECT * INTO STRICT s FROM submissions WHERE id = p_id FOR UPDATE;
  IF s.status <> 'ready' THEN RAISE EXCEPTION 'submission must be ready'; END IF;
  IF jsonb_typeof(p_tokens) <> 'array' OR jsonb_array_length(p_tokens) <> (SELECT count(*) FROM submission_tokens WHERE submission_id = p_id)
    OR (SELECT count(DISTINCT (x->>'position')::int) FROM jsonb_array_elements(p_tokens) x) <> jsonb_array_length(p_tokens) THEN
    RAISE EXCEPTION 'review every token exactly once';
  END IF;
  v_product := coalesce(p_product_id, s.product_id);
  IF v_product IS NOT NULL THEN
    SELECT brand_id INTO STRICT v_brand FROM products WHERE id = v_product FOR UPDATE;
    IF p_brand_id IS NOT NULL AND p_brand_id <> v_brand THEN RAISE EXCEPTION 'product brand mismatch'; END IF;
  ELSE
    v_brand := p_brand_id;
    IF v_brand IS NULL THEN
      INSERT INTO brands(name) VALUES (btrim(coalesce(p_brand_name, s.brand_name))) ON CONFLICT (lower(name)) DO UPDATE SET name = brands.name RETURNING id INTO v_brand;
    END IF;
    INSERT INTO products(brand_id, name) VALUES (v_brand, s.product_name)
      ON CONFLICT (brand_id, lower(name)) DO UPDATE SET name = products.name RETURNING id INTO v_product;
    PERFORM 1 FROM products WHERE id = v_product FOR UPDATE;
  END IF;
  SELECT coalesce(max(version), 0) + 1 INTO v_version FROM product_formulas WHERE product_id = v_product;
  UPDATE product_formulas SET is_current = false WHERE product_id = v_product AND is_current;
  INSERT INTO product_formulas(product_id, version, is_current, submission_id, approved_by, approved_at)
    VALUES (v_product, v_version, true, p_id, v_actor, now()) RETURNING id INTO v_formula;
  FOR t IN SELECT value FROM jsonb_array_elements(p_tokens) LOOP
    SELECT * INTO STRICT tok FROM submission_tokens WHERE submission_id = p_id AND position = (t->>'position')::int;
    IF t->>'resolution' IS NULL OR t->>'resolution' NOT IN ('matched','new','junk') THEN RAISE EXCEPTION 'resolve every token'; END IF;
    v_ingredient := NULL;
    IF t->>'resolution' = 'matched' THEN
      v_ingredient := (t->>'ingredient_id')::uuid;
      PERFORM 1 FROM ingredients WHERE id = v_ingredient AND merged_into_id IS NULL FOR UPDATE;
      IF NOT FOUND THEN RAISE EXCEPTION 'choose an active ingredient'; END IF;
    ELSIF t->>'resolution' = 'new' THEN
      v_name := btrim(coalesce(t->>'inci_name', tok.raw_text));
      INSERT INTO ingredients(inci_name) VALUES (v_name) RETURNING id INTO v_ingredient;
    END IF;
    UPDATE submission_tokens SET ingredient_id = v_ingredient, resolution = t->>'resolution'
      WHERE submission_id = p_id AND position = tok.position;
    IF t->>'resolution' <> 'junk' THEN
      INSERT INTO product_ingredients(formula_id, position, raw_text, ingredient_id, is_optional)
        VALUES (v_formula, tok.position, tok.raw_text, v_ingredient, coalesce((t->>'is_optional')::boolean, (tok.evidence->>'is_optional')::boolean, false));
      IF inci_normalize(tok.raw_text) <> (SELECT inci_normalize(inci_name) FROM ingredients WHERE id = v_ingredient) THEN
        INSERT INTO ingredient_aliases(ingredient_id, alias, alias_normalized) VALUES (v_ingredient, tok.raw_text, inci_normalize(tok.raw_text)) ON CONFLICT DO NOTHING;
      END IF;
    END IF;
  END LOOP;
  IF NOT EXISTS (SELECT 1 FROM product_ingredients WHERE formula_id = v_formula) THEN RAISE EXCEPTION 'formula requires at least one ingredient'; END IF;
  FOR p IN SELECT * FROM submission_photos WHERE submission_id = p_id LOOP
    IF NOT EXISTS (SELECT 1 FROM storage.objects dst JOIN storage.objects src
      ON src.bucket_id = 'product-submission-photos' AND src.name = p.storage_path
      WHERE dst.bucket_id = 'product-images' AND dst.name = p_id::text || '/' || p.sort_order::text || '.jpg'
        AND dst.metadata->>'size' = src.metadata->>'size'
        AND dst.metadata->>'mimetype' = src.metadata->>'mimetype') THEN
      RAISE EXCEPTION 'copy approved photos through Storage API before approval';
    END IF;
    INSERT INTO product_images(product_id, storage_path, sort_order, uploaded_by)
      VALUES (v_product, p_id::text || '/' || p.sort_order::text || '.jpg', p.sort_order, s.submitted_by);
  END LOOP;
  UPDATE submissions SET status = 'approved', product_id = v_product, reviewed_by = v_actor, reviewed_at = now() WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('submission', p_id, 'approve', to_jsonb(s), jsonb_build_object('product_id', v_product, 'formula_id', v_formula, 'tokens', p_tokens), v_actor, p_reason);
  RETURN v_product;
END;
$$;



CREATE POLICY curator_history ON product_formulas FOR SELECT TO authenticated USING ((SELECT auth.jwt()->'app_metadata'->>'glowly_curator') = 'true');

CREATE POLICY curator_history ON product_ingredients FOR SELECT TO authenticated USING ((SELECT auth.jwt()->'app_metadata'->>'glowly_curator') = 'true');

CREATE POLICY curator_submission_photos_read ON storage.objects FOR SELECT TO authenticated USING (bucket_id = 'product-submission-photos' AND (SELECT auth.jwt()->'app_metadata'->>'glowly_curator') = 'true');

CREATE POLICY curator_product_images_insert ON storage.objects FOR INSERT TO authenticated WITH CHECK (bucket_id = 'product-images' AND (SELECT auth.jwt()->'app_metadata'->>'glowly_curator') = 'true');

CREATE OR REPLACE FUNCTION ingredient_work_queue(p_verified boolean DEFAULT false, p_limit int DEFAULT 25)
RETURNS TABLE(ingredient_id uuid, inci_name text, usage_count bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT i.id, i.inci_name, count(pi.ingredient_id) FROM ingredients i
    LEFT JOIN product_ingredients pi ON pi.ingredient_id = i.id
    WHERE i.merged_into_id IS NULL AND (i.verified_at IS NOT NULL) = p_verified
      AND NOT EXISTS (SELECT 1 FROM ingredient_profiles p WHERE p.ingredient_id = i.id AND p.rating <> 'unrated')
      AND (NOT p_verified OR NOT EXISTS (SELECT 1 FROM ingredient_drafts d WHERE d.ingredient_id = i.id AND d.status = 'pending'))
    GROUP BY i.id ORDER BY count(pi.ingredient_id) DESC, i.created_at, i.id LIMIT least(greatest(p_limit, 1), 100);
$$;

REVOKE ALL ON FUNCTION glowly_source(text,text) FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON FUNCTION glowly_active_ingredient(uuid) FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON FUNCTION create_brand(text,text) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION create_brand(text,text) TO authenticated;

REVOKE ALL ON FUNCTION update_brand(uuid,text,text) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION update_brand(uuid,text,text) TO authenticated;

REVOKE ALL ON FUNCTION glowly_formula_items(uuid,jsonb,boolean) FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON FUNCTION create_product_manual(uuid,text,text,jsonb) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION create_product_manual(uuid,text,text,jsonb) TO authenticated;

REVOKE ALL ON FUNCTION update_product(uuid,uuid,text,text) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION update_product(uuid,uuid,text,text) TO authenticated;

REVOKE ALL ON FUNCTION update_formula_ingredients(uuid,jsonb) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION update_formula_ingredients(uuid,jsonb) TO authenticated;

REVOKE ALL ON FUNCTION create_ingredient(text,text) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION create_ingredient(text,text) TO authenticated;

REVOKE ALL ON FUNCTION update_ingredient(uuid,text,text) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION update_ingredient(uuid,text,text) TO authenticated;

REVOKE ALL ON FUNCTION unverify_ingredient(uuid,text) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION unverify_ingredient(uuid,text) TO authenticated;

REVOKE ALL ON FUNCTION add_ingredient_alias(uuid,text) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION add_ingredient_alias(uuid,text) TO authenticated;

REVOKE ALL ON FUNCTION remove_ingredient_alias(uuid) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION remove_ingredient_alias(uuid) TO authenticated;

REVOKE ALL ON FUNCTION upsert_ingredient_profile(uuid,text,text,text) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION upsert_ingredient_profile(uuid,text,text,text) TO authenticated;

REVOKE ALL ON FUNCTION delete_ingredient_profile(uuid) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION delete_ingredient_profile(uuid) TO authenticated;

REVOKE ALL ON FUNCTION set_ingredient_functions(uuid,uuid[],text) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION set_ingredient_functions(uuid,uuid[],text) TO authenticated;

REVOKE ALL ON FUNCTION set_ingredient_tags(uuid,uuid[],text) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION set_ingredient_tags(uuid,uuid[],text) TO authenticated;

REVOKE ALL ON FUNCTION upsert_ingredient_note(uuid,uuid,text,text,int,text) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION upsert_ingredient_note(uuid,uuid,text,text,int,text) TO authenticated;

REVOKE ALL ON FUNCTION delete_ingredient_note(uuid) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION delete_ingredient_note(uuid) TO authenticated;

REVOKE ALL ON FUNCTION upsert_ingredient_warning(uuid,uuid,text,text,text,text,text) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION upsert_ingredient_warning(uuid,uuid,text,text,text,text,text) TO authenticated;

REVOKE ALL ON FUNCTION delete_ingredient_warning(uuid) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION delete_ingredient_warning(uuid) TO authenticated;

REVOKE ALL ON FUNCTION upsert_ingredient_regulation(uuid,uuid,text,text,text,text,text,text,date) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION upsert_ingredient_regulation(uuid,uuid,text,text,text,text,text,text,date) TO authenticated;

REVOKE ALL ON FUNCTION delete_ingredient_regulation(uuid) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION delete_ingredient_regulation(uuid) TO authenticated;

REVOKE ALL ON FUNCTION add_ingredient_source(uuid,text,text,text) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION add_ingredient_source(uuid,text,text,text) TO authenticated;

REVOKE ALL ON FUNCTION remove_ingredient_source(uuid,uuid,text) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION remove_ingredient_source(uuid,uuid,text) TO authenticated;

REVOKE ALL ON FUNCTION upsert_tag(text,text) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION upsert_tag(text,text) TO authenticated;

REVOKE ALL ON FUNCTION upsert_function(text,text,text) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION upsert_function(text,text,text) TO authenticated;

REVOKE ALL ON FUNCTION rename_tag(uuid,text) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION rename_tag(uuid,text) TO authenticated;

REVOKE ALL ON FUNCTION rename_function(uuid,text) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION rename_function(uuid,text) TO authenticated;

REVOKE ALL ON FUNCTION retry_submission_job(uuid) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION retry_submission_job(uuid) TO authenticated;

REVOKE ALL ON FUNCTION approve_submission(uuid,jsonb,uuid,uuid,text,text) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION approve_submission(uuid,jsonb,uuid,uuid,text,text) TO authenticated;
