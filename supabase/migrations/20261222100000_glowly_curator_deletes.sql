CREATE FUNCTION public.delete_product(p_id uuid, p_reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb;
BEGIN
  IF nullif(btrim(p_reason), '') IS NULL THEN RAISE EXCEPTION 'delete reason required'; END IF;
  PERFORM 1 FROM products WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'product not found'; END IF;
  SELECT jsonb_build_object(
    'product', to_jsonb(p),
    'formulas', coalesce((SELECT jsonb_agg(to_jsonb(f) ORDER BY f.version) FROM product_formulas f WHERE f.product_id = p.id), '[]'::jsonb),
    'formula_ingredients', coalesce((SELECT jsonb_agg(to_jsonb(pi) ORDER BY pi.formula_id, pi.position) FROM product_ingredients pi JOIN product_formulas f ON f.id = pi.formula_id WHERE f.product_id = p.id), '[]'::jsonb),
    'images', coalesce((SELECT jsonb_agg(to_jsonb(img) ORDER BY img.sort_order) FROM product_images img WHERE img.product_id = p.id), '[]'::jsonb),
    'submission_ids', coalesce((SELECT jsonb_agg(s.id) FROM submissions s WHERE s.product_id = p.id), '[]'::jsonb)
  ) INTO v_before FROM products p WHERE p.id = p_id;
  DELETE FROM products WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('product', p_id, 'delete', v_before, NULL, v_actor, btrim(p_reason));
END;
$$;

CREATE FUNCTION public.delete_ingredient(p_id uuid, p_reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb; v_uses int; v_merged int;
BEGIN
  IF nullif(btrim(p_reason), '') IS NULL THEN RAISE EXCEPTION 'delete reason required'; END IF;
  PERFORM 1 FROM ingredients WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ingredient not found'; END IF;
  SELECT count(*) INTO v_uses FROM product_ingredients WHERE ingredient_id = p_id;
  IF v_uses > 0 THEN RAISE EXCEPTION 'ingredient is used in % product formula line(s); unlink it or use Merge into instead', v_uses; END IF;
  SELECT count(*) INTO v_merged FROM ingredients WHERE merged_into_id = p_id;
  IF v_merged > 0 THEN RAISE EXCEPTION 'ingredient is the merge target of % ingredient(s); use Merge into instead', v_merged; END IF;
  SELECT jsonb_build_object(
    'ingredient', to_jsonb(i),
    'aliases', coalesce((SELECT jsonb_agg(to_jsonb(r)) FROM ingredient_aliases r WHERE r.ingredient_id = p_id), '[]'::jsonb),
    'profile', (SELECT to_jsonb(r) FROM ingredient_profiles r WHERE r.ingredient_id = p_id),
    'functions', coalesce((SELECT jsonb_agg(to_jsonb(r)) FROM ingredient_functions r WHERE r.ingredient_id = p_id), '[]'::jsonb),
    'tags', coalesce((SELECT jsonb_agg(to_jsonb(r)) FROM ingredient_tags r WHERE r.ingredient_id = p_id), '[]'::jsonb),
    'notes', coalesce((SELECT jsonb_agg(to_jsonb(r)) FROM ingredient_notes r WHERE r.ingredient_id = p_id), '[]'::jsonb),
    'warnings', coalesce((SELECT jsonb_agg(to_jsonb(r)) FROM ingredient_warnings r WHERE r.ingredient_id = p_id), '[]'::jsonb),
    'regulations', coalesce((SELECT jsonb_agg(to_jsonb(r)) FROM ingredient_regulations r WHERE r.ingredient_id = p_id), '[]'::jsonb),
    'sources', coalesce((SELECT jsonb_agg(to_jsonb(r)) FROM ingredient_sources r WHERE r.ingredient_id = p_id), '[]'::jsonb),
    'interactions', coalesce((SELECT jsonb_agg(to_jsonb(r)) FROM ingredient_interactions r WHERE p_id IN (r.ingredient_a_id, r.ingredient_b_id)), '[]'::jsonb),
    'drafts', coalesce((SELECT jsonb_agg(to_jsonb(r)) FROM ingredient_drafts r WHERE r.ingredient_id = p_id), '[]'::jsonb),
    'submission_tokens', coalesce((SELECT jsonb_agg(to_jsonb(r)) FROM submission_tokens r WHERE p_id IN (r.ingredient_id, r.suggested_ingredient_id)), '[]'::jsonb)
  ) INTO v_before FROM ingredients i WHERE i.id = p_id;
  UPDATE submission_tokens SET resolution = 'pending' WHERE ingredient_id = p_id AND resolution = 'matched';
  DELETE FROM ingredients WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_id, 'delete', v_before, NULL, v_actor, btrim(p_reason));
END;
$$;

CREATE FUNCTION public.delete_brand(p_id uuid, p_reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb; v_products int;
BEGIN
  IF nullif(btrim(p_reason), '') IS NULL THEN RAISE EXCEPTION 'delete reason required'; END IF;
  PERFORM 1 FROM brands WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'brand not found'; END IF;
  SELECT count(*) INTO v_products FROM products WHERE brand_id = p_id;
  IF v_products > 0 THEN RAISE EXCEPTION 'brand still has % product(s); delete or move those products first', v_products; END IF;
  SELECT to_jsonb(b) INTO v_before FROM brands b WHERE b.id = p_id;
  DELETE FROM brands WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('brand', p_id, 'delete', v_before, NULL, v_actor, btrim(p_reason));
END;
$$;

REVOKE ALL ON FUNCTION public.delete_product(uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.delete_product(uuid,text) TO authenticated;
REVOKE ALL ON FUNCTION public.delete_ingredient(uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.delete_ingredient(uuid,text) TO authenticated;
REVOKE ALL ON FUNCTION public.delete_brand(uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.delete_brand(uuid,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.undo_audit_log_entry(p_audit_id uuid, p_reason text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); a audit_log; v_table text; v_key jsonb; v_current jsonb; v_columns text; v_assignments text; v_id uuid; v_ref record; v_has_reference boolean;
BEGIN
  SELECT * INTO STRICT a FROM audit_log WHERE id = p_audit_id FOR UPDATE;
  IF a.action = 'delete' AND a.entity_type IN ('product','ingredient','brand') THEN RAISE EXCEPTION 'action delete is not auto-reversible'; END IF;
  IF EXISTS (SELECT 1 FROM audit_log WHERE action = 'undo' AND payload->>'reverted_audit_id' = p_audit_id::text) THEN RAISE EXCEPTION 'audit entry already undone'; END IF;
  IF a.action NOT IN ('create','update','upsert','delete','rename','unverify','edit_formula','add_alias','remove_alias','upsert_profile','delete_profile','set_functions','set_tags','upsert_note','delete_note','upsert_warning','delete_warning','upsert_regulation','delete_regulation','add_source','remove_source') THEN
    RAISE EXCEPTION 'action % is not auto-reversible', a.action;
  END IF;
  v_table := CASE a.entity_type
    WHEN 'brand' THEN 'brands' WHEN 'product' THEN 'products' WHEN 'product_formula' THEN 'product_formulas'
    WHEN 'ingredient' THEN 'ingredients' WHEN 'ingredient_profile' THEN 'ingredient_profiles'
    WHEN 'ingredient_alias' THEN 'ingredient_aliases' WHEN 'ingredient_function' THEN 'ingredient_functions'
    WHEN 'ingredient_tag' THEN 'ingredient_tags' WHEN 'ingredient_note' THEN 'ingredient_notes'
    WHEN 'ingredient_warning' THEN 'ingredient_warnings' WHEN 'ingredient_regulation' THEN 'ingredient_regulations'
    WHEN 'ingredient_source' THEN 'ingredient_sources' WHEN 'ingredient_interaction' THEN 'ingredient_interactions'
    WHEN 'tag' THEN 'tags' WHEN 'function' THEN 'functions' END;
  IF v_table IS NULL OR (a."before" IS NULL AND a."after" IS NULL) THEN RAISE EXCEPTION 'entry lacks a reversible catalog snapshot'; END IF;
  IF a.entity_type = 'product_formula' AND a.action = 'edit_formula' THEN
    PERFORM 1 FROM product_formulas WHERE id = a.entity_id FOR UPDATE;
    SELECT to_jsonb(f) || jsonb_build_object('items', coalesce((SELECT jsonb_agg(to_jsonb(pi) ORDER BY position) FROM product_ingredients pi WHERE formula_id = a.entity_id), '[]'::jsonb)) INTO v_current FROM product_formulas f WHERE id = a.entity_id;
    IF v_current IS DISTINCT FROM a."after" THEN RAISE EXCEPTION 'record changed since audit entry'; END IF;
    PERFORM glowly_formula_items(a.entity_id, a."before"->'items', false);
  ELSIF a.action IN ('set_functions','set_tags') THEN
    PERFORM glowly_active_ingredient(a.entity_id);
    EXECUTE format('SELECT jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text) FROM public.%I t WHERE ingredient_id = $1', v_table) INTO v_current USING a.entity_id;
    IF v_current IS DISTINCT FROM (SELECT jsonb_agg(value ORDER BY value::text) FROM jsonb_array_elements(a."after")) THEN RAISE EXCEPTION 'record changed since audit entry'; END IF;
    EXECUTE format('DELETE FROM public.%I WHERE ingredient_id = $1', v_table) USING a.entity_id;
    EXECUTE format('INSERT INTO public.%I SELECT * FROM jsonb_populate_recordset(NULL::public.%I, $1)', v_table, v_table) USING coalesce(a."before", '[]'::jsonb);
  ELSE
    SELECT jsonb_object_agg(att.attname, coalesce(a."after", a."before")->att.attname) INTO v_key
      FROM pg_index idx JOIN pg_attribute att ON att.attrelid = idx.indrelid AND att.attnum = ANY(idx.indkey)
      WHERE idx.indrelid = format('public.%I', v_table)::regclass AND idx.indisprimary;
    IF jsonb_typeof(coalesce(a."after", a."before")) <> 'object' OR (SELECT count(*) FROM jsonb_object_keys(coalesce(a."after", a."before"))) <> (SELECT count(*) FROM pg_attribute WHERE attrelid = format('public.%I', v_table)::regclass AND attnum > 0 AND NOT attisdropped) THEN RAISE EXCEPTION 'entry lacks full row snapshot'; END IF;
    IF v_key IS NULL OR EXISTS (SELECT 1 FROM jsonb_each(v_key) WHERE value = 'null'::jsonb) THEN RAISE EXCEPTION 'entry lacks primary key snapshot'; END IF;
    EXECUTE format('SELECT to_jsonb(t) FROM public.%I t WHERE to_jsonb(t) @> $1 FOR UPDATE', v_table) INTO v_current USING v_key;
    IF v_current IS DISTINCT FROM a."after" THEN RAISE EXCEPTION 'record changed since audit entry'; END IF;
    IF a."before" IS NULL THEN
      FOR v_ref IN SELECT c.conrelid::regclass AS relation, string_agg(format('r.%I = t.%I', child.attname, parent.attname), ' AND ') AS predicate
        FROM pg_constraint c JOIN LATERAL unnest(c.conkey, c.confkey) AS keys(child_num, parent_num) ON true
        JOIN pg_attribute child ON child.attrelid = c.conrelid AND child.attnum = keys.child_num
        JOIN pg_attribute parent ON parent.attrelid = c.confrelid AND parent.attnum = keys.parent_num
        WHERE c.contype = 'f' AND c.confrelid = format('public.%I', v_table)::regclass
        GROUP BY c.oid, c.conrelid LOOP
        EXECUTE format('SELECT EXISTS (SELECT 1 FROM %s r JOIN public.%I t ON %s WHERE to_jsonb(t) @> $1)', v_ref.relation, v_table, v_ref.predicate) INTO v_has_reference USING v_key;
        IF v_has_reference THEN RAISE EXCEPTION 'cannot undo insert while dependent records exist'; END IF;
      END LOOP;
      EXECUTE format('DELETE FROM public.%I t WHERE to_jsonb(t) @> $1', v_table) USING v_key;
    ELSE
      SELECT string_agg(format('%I', attname), ', '), string_agg(format('%1$I = restored.%1$I', attname), ', ') INTO v_columns, v_assignments
        FROM pg_attribute WHERE attrelid = format('public.%I', v_table)::regclass AND attnum > 0 AND NOT attisdropped;
      IF v_current IS NULL THEN
        EXECUTE format('INSERT INTO public.%I (%s) SELECT %s FROM jsonb_populate_record(NULL::public.%I, $1)', v_table, v_columns, v_columns, v_table) USING a."before";
      ELSE
        EXECUTE format('UPDATE public.%I t SET %s FROM jsonb_populate_record(NULL::public.%I, $1) restored WHERE to_jsonb(t) @> $2', v_table, v_assignments, v_table) USING a."before", v_key;
      END IF;
    END IF;
  END IF;
  INSERT INTO audit_log(entity_type, entity_id, action, actor, reason, "before", "after", payload)
    VALUES (a.entity_type, a.entity_id, 'undo', v_actor, nullif(btrim(p_reason), ''), a."after", a."before",
      jsonb_build_object('reverted_audit_id', p_audit_id, 'reason', nullif(btrim(p_reason), ''))) RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;
