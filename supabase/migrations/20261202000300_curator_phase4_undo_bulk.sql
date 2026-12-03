ALTER TABLE curator_audit ADD COLUMN IF NOT EXISTS seq BIGINT;
ALTER TABLE curator_audit ADD COLUMN IF NOT EXISTS undoes_id UUID REFERENCES curator_audit(id);
CREATE SEQUENCE IF NOT EXISTS curator_audit_seq OWNED BY curator_audit.seq;
UPDATE curator_audit c SET seq = o.seq
  FROM (SELECT id, (SELECT coalesce(max(seq), 0) FROM curator_audit) + row_number() OVER (ORDER BY created_at, id) AS seq FROM curator_audit WHERE seq IS NULL) o
  WHERE c.id = o.id;
SELECT setval('curator_audit_seq', coalesce((SELECT max(seq) FROM curator_audit), 1), (SELECT max(seq) FROM curator_audit) IS NOT NULL);
ALTER TABLE curator_audit ALTER COLUMN seq SET DEFAULT nextval('curator_audit_seq');
ALTER TABLE curator_audit ALTER COLUMN seq SET NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS curator_audit_seq_key ON curator_audit(seq);
CREATE UNIQUE INDEX IF NOT EXISTS curator_audit_undoes_id_key ON curator_audit(undoes_id);
ALTER TABLE curator_audit DROP CONSTRAINT IF EXISTS curator_audit_undo_target;
ALTER TABLE curator_audit ADD CONSTRAINT curator_audit_undo_target CHECK ((action = 'undo') = (undoes_id IS NOT NULL));
REVOKE ALL ON SEQUENCE curator_audit_seq FROM PUBLIC, anon, authenticated;
GRANT USAGE, SELECT ON SEQUENCE curator_audit_seq TO service_role;

CREATE OR REPLACE FUNCTION curator_row_matches(p_table TEXT, p_key TEXT, p_id UUID, p_columns TEXT[], p_values JSONB)
RETURNS BOOLEAN LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_match BOOLEAN;
BEGIN
  PERFORM assert_curator_or_service();
  EXECUTE format('SELECT ROW(%s) IS NOT DISTINCT FROM ROW(%s) FROM %I t, jsonb_populate_record(NULL::%I, $1) r WHERE t.%I = $2',
    (SELECT string_agg(format('t.%I', c), ', ' ORDER BY o) FROM unnest(p_columns) WITH ORDINALITY u(c, o)),
    (SELECT string_agg(format('r.%I', c), ', ' ORDER BY o) FROM unnest(p_columns) WITH ORDINALITY u(c, o)),
    p_table, p_table, p_key) INTO v_match USING p_values, p_id;
  RETURN v_match;
END;
$$;

CREATE OR REPLACE FUNCTION curator_restore_row(p_table TEXT, p_key TEXT, p_id UUID, p_columns TEXT[], p_values JSONB)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  EXECUTE format('UPDATE %I t SET (%s) = (SELECT %s FROM jsonb_populate_record(NULL::%I, $1) r) WHERE t.%I = $2',
    p_table,
    (SELECT string_agg(format('%I', c), ', ' ORDER BY o) FROM unnest(p_columns) WITH ORDINALITY u(c, o)),
    (SELECT string_agg(format('r.%I', c), ', ' ORDER BY o) FROM unnest(p_columns) WITH ORDINALITY u(c, o)),
    p_table, p_key) USING p_values, p_id;
END;
$$;

CREATE OR REPLACE FUNCTION curator_rename_function_assignments(p_source TEXT, p_target TEXT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  UPDATE ingredient_information SET functions = ARRAY(SELECT f FROM (SELECT CASE WHEN f = p_source THEN p_target ELSE f END AS f, min(ord) AS ord FROM unnest(functions) WITH ORDINALITY a(f, ord) GROUP BY CASE WHEN f = p_source THEN p_target ELSE f END) d ORDER BY ord)
    WHERE p_source = ANY(functions);
  UPDATE ingredient_enrichment_queue SET proposal = jsonb_set(proposal, '{functions}',
    (SELECT coalesce(jsonb_agg(f ORDER BY ord), '[]') FROM (SELECT CASE WHEN f = p_source THEN p_target ELSE f END AS f, min(ord) AS ord FROM jsonb_array_elements_text(proposal->'functions') WITH ORDINALITY a(f, ord) GROUP BY CASE WHEN f = p_source THEN p_target ELSE f END) d))
    WHERE proposal->'functions' ? p_source;
END;
$$;

CREATE OR REPLACE FUNCTION curator_undo_plan(p_audit_id UUID)
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  a curator_audit%ROWTYPE;
  v_entity TEXT;
  v_table TEXT;
  v_key TEXT := 'id';
  v_columns TEXT[];
  v_restore JSONB;
  v_after JSONB;
  v_match BOOLEAN;
  v_alias_audit_id UUID;
  v_ids UUID[];
  v_changes JSONB;
BEGIN
  PERFORM assert_curator_or_service();
  SELECT * INTO a FROM curator_audit WHERE id = p_audit_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'This history entry no longer exists.'; END IF;
  v_entity := CASE a.entity_type WHEN 'ingredient_function' THEN 'function' ELSE a.entity_type END;
  IF a.action = 'undo' THEN RAISE EXCEPTION 'An undo cannot itself be undone. Make the change again instead.'; END IF;
  IF EXISTS (SELECT 1 FROM curator_audit WHERE undoes_id = a.id) THEN RAISE EXCEPTION 'This change has already been undone.'; END IF;
  IF a.action IN ('merge', 'merge_into') THEN
    RAISE EXCEPTION 'Merges cannot be undone. The survivor may have gained product lines, aliases or assignments since, and splitting them back would mean guessing. Fix the survivor by hand.';
  END IF;
  IF a.entity_type = 'ingredient' AND a.action = 'rename' AND coalesce((a.after->>'keep_previous_name')::BOOLEAN, false) THEN
    SELECT id INTO v_alias_audit_id FROM curator_audit
      WHERE entity_type = 'ingredient' AND entity_id = a.entity_id AND action = 'add_alias' AND created_at = a.created_at
        AND after->>'alias' = a.before->>'inci_name' AND after->>'language' = 'en'
        AND NOT EXISTS (SELECT 1 FROM curator_audit u WHERE u.undoes_id = curator_audit.id)
      ORDER BY seq DESC LIMIT 1;
  END IF;
  IF EXISTS (SELECT 1 FROM curator_audit n
    WHERE n.entity_type = a.entity_type AND n.entity_id = a.entity_id AND (n.created_at, n.seq) > (a.created_at, a.seq)
      AND n.action <> 'undo' AND n.id IS DISTINCT FROM v_alias_audit_id
      AND NOT EXISTS (SELECT 1 FROM curator_audit u WHERE u.undoes_id = n.id)) THEN
    RAISE EXCEPTION 'A later change to this % is in the way. Undo the newer change first.', v_entity;
  END IF;
  v_after := a.after;
  v_restore := a.before;

  IF a.entity_type = 'product' AND a.action IN ('unpublish', 'republish') THEN
    v_table := 'products'; v_columns := ARRAY['published', 'unpublished_reason', 'unpublished_at'];
  ELSIF a.entity_type = 'product' AND a.action = 'update_details' THEN
    v_table := 'products'; v_columns := ARRAY['name', 'brand_id', 'slug', 'short_description'];
    IF NOT EXISTS (SELECT 1 FROM brands WHERE id = (a.before->>'brand_id')::UUID AND NOT retired) THEN RAISE EXCEPTION 'The earlier brand has since been merged or retired.'; END IF;
    IF EXISTS (SELECT 1 FROM products WHERE id <> a.entity_id AND brand_id = (a.before->>'brand_id')::UUID AND lower(name) = lower(a.before->>'name')) THEN RAISE EXCEPTION 'Another product now has the earlier brand and name.'; END IF;
    IF EXISTS (SELECT 1 FROM products WHERE id <> a.entity_id AND slug = a.before->>'slug') THEN RAISE EXCEPTION 'Another product now uses the earlier URL slug.'; END IF;
  ELSIF a.entity_type = 'product' AND a.action = 'revise_ingredients' THEN
    IF NOT EXISTS (SELECT 1 FROM products WHERE id = a.entity_id) THEN RAISE EXCEPTION 'This product no longer exists.'; END IF;
    IF ARRAY(SELECT ingredient_id FROM product_ingredients WHERE product_id = a.entity_id ORDER BY position, id)
      IS DISTINCT FROM ARRAY(SELECT x::UUID FROM jsonb_array_elements_text(a.after->'ingredient_ids') WITH ORDINALITY e(x, o) ORDER BY o) THEN
      RAISE EXCEPTION 'A later change to this product is in the way: its formula differs from this entry.';
    END IF;
    v_ids := ARRAY(SELECT x::UUID FROM jsonb_array_elements_text(a.before->'ingredient_ids') WITH ORDINALITY e(x, o) ORDER BY o);
    IF coalesce(cardinality(v_ids), 0) = 0 THEN RAISE EXCEPTION 'The earlier formula was empty, and a product must keep at least one ingredient.'; END IF;
    IF EXISTS (SELECT 1 FROM unnest(v_ids) x WHERE NOT EXISTS (SELECT 1 FROM ingredients i WHERE i.id = x AND NOT i.retired)) THEN
      RAISE EXCEPTION 'An ingredient in the earlier formula has since been retired or merged.';
    END IF;
    IF EXISTS (SELECT 1 FROM product_ingredients WHERE product_id <> a.entity_id GROUP BY product_id HAVING array_agg(ingredient_id ORDER BY position) = v_ids) THEN
      RAISE EXCEPTION 'Another product already has the earlier formula.';
    END IF;
    RETURN jsonb_build_object('audit_id', a.id, 'changes', jsonb_build_array(jsonb_build_object('field', 'ingredient_ids', 'current', a.after->'ingredient_ids', 'restored', a.before->'ingredient_ids')));
  ELSIF a.entity_type = 'ingredient' AND a.action IN ('retire', 'restore') THEN
    v_table := 'ingredients'; v_columns := ARRAY['retired', 'retired_reason', 'retired_at'];
    IF NOT (a.before->>'retired')::BOOLEAN AND EXISTS (SELECT 1 FROM ingredients WHERE id = a.entity_id AND merged_into_id IS NOT NULL) THEN
      RAISE EXCEPTION 'Merged ingredients cannot be restored; use the survivor.';
    END IF;
  ELSIF a.entity_type = 'ingredient' AND a.action = 'update_information' THEN
    v_table := 'ingredient_information'; v_key := 'ingredient_id'; v_columns := ARRAY['rating', 'functions'];
    v_restore := jsonb_build_object('rating', NULL, 'functions', '[]'::JSONB) || a.before;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_restore->'functions') f WHERE NOT EXISTS (SELECT 1 FROM ingredient_function_catalog_entries c WHERE c.slug = f)) THEN
      RAISE EXCEPTION 'A function in the earlier version has since been renamed or merged.';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_restore->'functions') f JOIN ingredient_function_catalog_entries c ON c.slug = f WHERE c.retired AND NOT (a.after->'functions' ? f)) THEN
      RAISE EXCEPTION 'A function in the earlier version has since been retired.';
    END IF;
  ELSIF a.entity_type = 'ingredient' AND a.action = 'update_writeup' THEN
    v_table := 'ingredient_writeups'; v_key := 'ingredient_id'; v_columns := ARRAY['quick_facts', 'summary', 'details'];
    v_restore := jsonb_build_object('quick_facts', '[]'::JSONB, 'summary', NULL, 'details', NULL) || a.before;
  ELSIF a.entity_type = 'ingredient' AND a.action = 'rename' THEN
    v_table := 'ingredients'; v_columns := ARRAY['inci_name', 'slug'];
    IF EXISTS (SELECT 1 FROM ingredients WHERE id <> a.entity_id AND (inci_name = a.before->>'inci_name' OR normalized_name = inci_normalize(a.before->>'inci_name'))) THEN
      RAISE EXCEPTION 'Another ingredient now has the earlier INCI name.';
    END IF;
    IF EXISTS (SELECT 1 FROM ingredients WHERE id <> a.entity_id AND slug = a.before->>'slug') THEN RAISE EXCEPTION 'Another ingredient now uses the earlier slug.'; END IF;
  ELSIF a.entity_type = 'ingredient' AND a.action = 'add_alias' THEN
    IF NOT EXISTS (SELECT 1 FROM ingredient_aliases WHERE ingredient_id = a.entity_id AND alias = a.after->>'alias' AND language = a.after->>'language' AND alias_type::TEXT = a.after->>'alias_type') THEN
      RAISE EXCEPTION 'A later change to this ingredient is in the way: the alias is no longer present.';
    END IF;
    RETURN jsonb_build_object('audit_id', a.id, 'changes', jsonb_build_array(jsonb_build_object('field', 'alias', 'current', a.after, 'restored', NULL)));
  ELSIF a.entity_type = 'ingredient' AND a.action = 'remove_alias' THEN
    IF NOT EXISTS (SELECT 1 FROM ingredients WHERE id = a.entity_id) THEN RAISE EXCEPTION 'This ingredient no longer exists.'; END IF;
    IF EXISTS (SELECT 1 FROM ingredient_aliases WHERE ingredient_id = a.entity_id AND alias = a.before->>'alias' AND language = a.before->>'language') THEN
      RAISE EXCEPTION 'A later change to this ingredient is in the way: the alias is present again.';
    END IF;
    RETURN jsonb_build_object('audit_id', a.id, 'changes', jsonb_build_array(jsonb_build_object('field', 'alias', 'current', NULL, 'restored', a.before)));
  ELSIF a.entity_type = 'ingredient_function' AND a.action IN ('retire', 'restore') THEN
    v_table := 'ingredient_function_catalog_entries'; v_columns := ARRAY['retired', 'retired_reason', 'retired_at'];
    v_restore := a.before->'source'; v_after := a.after->'entry';
    IF NOT (v_restore->>'retired')::BOOLEAN AND EXISTS (SELECT 1 FROM ingredient_function_catalog_entries WHERE id = a.entity_id AND merged_into_slug IS NOT NULL) THEN
      RAISE EXCEPTION 'Merged functions cannot be restored.';
    END IF;
  ELSIF a.entity_type = 'ingredient_function' AND a.action = 'rename' THEN
    v_table := 'ingredient_function_catalog_entries'; v_columns := ARRAY['slug'];
    v_restore := a.before->'source'; v_after := a.after->'entry';
    IF EXISTS (SELECT 1 FROM ingredient_function_catalog_entries WHERE id <> a.entity_id AND slug = v_restore->>'slug') THEN
      RAISE EXCEPTION 'Another function now uses the earlier slug.';
    END IF;
  ELSIF a.entity_type = 'brand' AND a.action = 'update' THEN
    v_table := 'brands'; v_columns := ARRAY['name', 'slug'];
    IF EXISTS (SELECT 1 FROM brands WHERE id = a.entity_id AND retired) THEN RAISE EXCEPTION 'Merged brands cannot be edited.'; END IF;
    IF EXISTS (SELECT 1 FROM brands WHERE id <> a.entity_id AND upper(trim(name)) = upper(trim(a.before->>'name'))) THEN RAISE EXCEPTION 'Another brand now has the earlier name.'; END IF;
    IF EXISTS (SELECT 1 FROM brands WHERE id <> a.entity_id AND slug = a.before->>'slug') THEN RAISE EXCEPTION 'Another brand now uses the earlier slug.'; END IF;
  ELSE
    RAISE EXCEPTION 'This kind of change cannot be undone.';
  END IF;

  IF v_restore IS NULL OR v_after IS NULL OR NOT (v_restore ?& v_columns AND v_after ?& v_columns) THEN
    RAISE EXCEPTION 'This history entry is missing the fields needed to undo it.';
  END IF;
  v_match := curator_row_matches(v_table, v_key, a.entity_id, v_columns, v_after);
  IF v_match IS NULL THEN RAISE EXCEPTION 'This % no longer exists.', v_entity; END IF;
  IF NOT v_match THEN RAISE EXCEPTION 'A later change to this % is in the way: its current values differ from this entry.', v_entity; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('field', c, 'current', v_after->c, 'restored', v_restore->c) ORDER BY o), '[]') INTO v_changes
    FROM unnest(v_columns) WITH ORDINALITY u(c, o) WHERE v_after->c IS DISTINCT FROM v_restore->c;
  IF v_alias_audit_id IS NOT NULL AND EXISTS (SELECT 1 FROM ingredient_aliases WHERE ingredient_id = a.entity_id AND alias = a.before->>'inci_name' AND language = 'en') THEN
    v_changes := v_changes || jsonb_build_array(jsonb_build_object('field', 'alias', 'current', jsonb_build_object('alias', a.before->>'inci_name', 'language', 'en'), 'restored', NULL));
  ELSE
    v_alias_audit_id := NULL;
  END IF;
  RETURN jsonb_build_object('audit_id', a.id, 'changes', v_changes, 'table', v_table, 'key', v_key, 'columns', to_jsonb(v_columns), 'restore', v_restore, 'alias_audit_id', v_alias_audit_id);
END;
$$;

CREATE OR REPLACE FUNCTION preview_curator_undo(p_audit_ids UUID[])
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_id UUID; v_plan JSONB; v_out JSONB := '[]';
BEGIN
  PERFORM assert_curator_or_service();
  FOR v_id IN SELECT DISTINCT x FROM unnest(p_audit_ids) x WHERE x IS NOT NULL LOOP
    BEGIN
      v_plan := curator_undo_plan(v_id);
      v_out := v_out || jsonb_build_array(jsonb_build_object('audit_id', v_id, 'ok', true, 'error', NULL, 'changes', v_plan->'changes'));
    EXCEPTION WHEN OTHERS THEN
      v_out := v_out || jsonb_build_array(jsonb_build_object('audit_id', v_id, 'ok', false, 'error', SQLERRM, 'changes', '[]'::JSONB));
    END;
  END LOOP;
  RETURN v_out;
END;
$$;

CREATE OR REPLACE FUNCTION undo_curator_change(p_audit_id UUID, p_actor TEXT, p_reason TEXT)
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  a curator_audit%ROWTYPE;
  v_reason TEXT;
  v_plan JSONB;
  v_normalized TEXT;
  v_id UUID;
BEGIN
  PERFORM assert_curator_or_service();
  v_reason := curator_reason(p_reason);
  IF nullif(trim(p_actor), '') IS NULL THEN RAISE EXCEPTION 'actor is required'; END IF;
  LOCK TABLE curator_audit, products, product_ingredients, ingredients, ingredient_information, ingredient_writeups, ingredient_aliases,
    ingredient_function_catalog_entries, ingredient_enrichment_queue, brands, brand_product_domains IN SHARE ROW EXCLUSIVE MODE;
  v_plan := curator_undo_plan(p_audit_id);
  SELECT * INTO a FROM curator_audit WHERE id = p_audit_id;
  IF a.action = 'revise_ingredients' THEN
    DELETE FROM product_ingredients WHERE product_id = a.entity_id;
    INSERT INTO product_ingredients(product_id, ingredient_id, position)
      SELECT a.entity_id, x::UUID, o::INTEGER FROM jsonb_array_elements_text(a.before->'ingredient_ids') WITH ORDINALITY e(x, o);
    UPDATE products SET updated_at = now() WHERE id = a.entity_id;
  ELSIF a.action = 'add_alias' THEN
    DELETE FROM ingredient_aliases WHERE ingredient_id = a.entity_id AND alias = a.after->>'alias' AND language = a.after->>'language';
  ELSIF a.action = 'remove_alias' THEN
    INSERT INTO ingredient_aliases(ingredient_id, alias, alias_type, language)
      VALUES (a.entity_id, a.before->>'alias', (a.before->>'alias_type')::alias_type, a.before->>'language');
  ELSE
    IF a.entity_type = 'brand' THEN SELECT normalized INTO v_normalized FROM brands WHERE id = a.entity_id; END IF;
    PERFORM curator_restore_row(v_plan->>'table', v_plan->>'key', a.entity_id, ARRAY(SELECT jsonb_array_elements_text(v_plan->'columns')), v_plan->'restore');
    IF a.entity_type = 'product' THEN UPDATE products SET updated_at = now() WHERE id = a.entity_id; END IF;
    IF a.entity_type = 'brand' THEN
      INSERT INTO brand_product_domains(normalized_brand_name, domain)
        SELECT (SELECT normalized FROM brands WHERE id = a.entity_id), domain FROM brand_product_domains WHERE normalized_brand_name = v_normalized
        ON CONFLICT DO NOTHING;
    END IF;
    IF a.entity_type = 'ingredient_function' AND a.action = 'rename' THEN
      PERFORM curator_rename_function_assignments(a.after#>>'{entry,slug}', a.before#>>'{source,slug}');
    END IF;
    IF v_plan->>'alias_audit_id' IS NOT NULL THEN
      DELETE FROM ingredient_aliases WHERE ingredient_id = a.entity_id AND alias = a.before->>'inci_name' AND language = 'en';
    END IF;
  END IF;
  INSERT INTO curator_audit(entity_type, entity_id, action, actor, before, after, reason, undoes_id)
    VALUES (a.entity_type, a.entity_id, 'undo', trim(p_actor),
      (SELECT coalesce(jsonb_object_agg(c->>'field', c->'current'), '{}') FROM jsonb_array_elements(v_plan->'changes') c),
      (SELECT coalesce(jsonb_object_agg(c->>'field', c->'restored'), '{}') FROM jsonb_array_elements(v_plan->'changes') c),
      v_reason, a.id)
    RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION curator_bulk_state(p_entity TEXT, p_id UUID)
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  IF p_entity = 'product' THEN RETURN (SELECT jsonb_build_object('label', name, 'row', to_jsonb(t)) FROM products t WHERE id = p_id);
  ELSIF p_entity = 'ingredient' THEN RETURN (SELECT jsonb_build_object('label', inci_name, 'row', to_jsonb(t)) FROM ingredients t WHERE id = p_id);
  ELSIF p_entity = 'ingredient_function' THEN RETURN (SELECT jsonb_build_object('label', slug, 'row', to_jsonb(t)) FROM ingredient_function_catalog_entries t WHERE id = p_id);
  ELSIF p_entity = 'brand' THEN RETURN (SELECT jsonb_build_object('label', name, 'row', to_jsonb(t)) FROM brands t WHERE id = p_id);
  END IF;
  RAISE EXCEPTION 'unsupported bulk entity';
END;
$$;

CREATE OR REPLACE FUNCTION curator_preview_errors(p_preview JSONB)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF jsonb_array_length(p_preview->'errors') > 0 THEN
    RAISE EXCEPTION '%', (SELECT string_agg(e, '; ') FROM jsonb_array_elements_text(p_preview->'errors') e);
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION curator_bulk_run(p_entity TEXT, p_operation TEXT, p_ids UUID[], p_target UUID, p_actor TEXT, p_reason TEXT, p_expected JSONB)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_reason TEXT;
  v_id UUID;
  v_state JSONB;
  v_target JSONB;
  v_hash TEXT;
  v_error TEXT;
  v_affected BIGINT;
  v_preview JSONB;
  v_results JSONB := '[]';
BEGIN
  PERFORM assert_curator_or_service();
  v_reason := curator_reason(p_reason);
  IF nullif(trim(p_actor), '') IS NULL THEN RAISE EXCEPTION 'actor is required'; END IF;
  IF coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 100 OR array_position(p_ids, NULL) IS NOT NULL THEN RAISE EXCEPTION 'select between 1 and 100 items'; END IF;
  IF (p_entity, p_operation) NOT IN (('product', 'unpublish'), ('product', 'republish'), ('ingredient', 'retire'), ('ingredient', 'restore'),
    ('ingredient_function', 'retire'), ('ingredient_function', 'restore'), ('ingredient_function', 'merge'), ('brand', 'merge')) THEN
    RAISE EXCEPTION 'unsupported bulk action';
  END IF;
  IF (p_operation = 'merge') <> (p_target IS NOT NULL) THEN RAISE EXCEPTION 'a survivor is required for merges and only for merges'; END IF;
  LOCK TABLE curator_audit, products, ingredients, ingredient_information, ingredient_function_catalog_entries, ingredient_enrichment_queue,
    brands, brand_product_domains IN SHARE ROW EXCLUSIVE MODE;
  IF p_target IS NOT NULL THEN
    v_target := curator_bulk_state(p_entity, p_target);
    IF v_target IS NULL THEN RAISE EXCEPTION 'survivor not found'; END IF;
  END IF;
  FOR v_id IN SELECT x FROM unnest(p_ids) WITH ORDINALITY u(x, o) GROUP BY x ORDER BY min(o) LOOP
    v_error := NULL; v_affected := NULL; v_hash := NULL;
    v_state := curator_bulk_state(p_entity, v_id);
    BEGIN
      IF v_state IS NULL THEN RAISE EXCEPTION 'Not found.'; END IF;
      v_hash := md5((v_state->'row')::TEXT);
      IF p_expected IS NOT NULL AND p_expected->>v_id::TEXT IS DISTINCT FROM v_hash THEN RAISE EXCEPTION 'Changed since the preview. Preview again.'; END IF;
      IF v_id = p_target THEN RAISE EXCEPTION 'This is the survivor.'; END IF;
      IF p_entity = 'product' AND p_operation = 'unpublish' THEN
        IF NOT (v_state#>>'{row,published}')::BOOLEAN THEN RAISE EXCEPTION 'Already pulled back.'; END IF;
        PERFORM unpublish_product(v_id, v_reason, p_actor);
      ELSIF p_entity = 'product' AND p_operation = 'republish' THEN
        IF (v_state#>>'{row,published}')::BOOLEAN THEN RAISE EXCEPTION 'Already published.'; END IF;
        PERFORM republish_product(v_id, v_reason, p_actor);
      ELSIF p_entity = 'ingredient' AND p_operation = 'retire' THEN
        IF (v_state#>>'{row,retired}')::BOOLEAN THEN RAISE EXCEPTION 'Already retired.'; END IF;
        v_affected := (SELECT count(DISTINCT product_id) FROM product_ingredients WHERE ingredient_id = v_id);
        PERFORM retire_ingredient(v_id, v_reason, p_actor);
      ELSIF p_entity = 'ingredient' AND p_operation = 'restore' THEN
        IF NOT (v_state#>>'{row,retired}')::BOOLEAN THEN RAISE EXCEPTION 'Already active.'; END IF;
        IF v_state#>>'{row,merged_into_id}' IS NOT NULL THEN RAISE EXCEPTION 'Merged ingredients cannot be restored; use the survivor.'; END IF;
        PERFORM restore_ingredient(v_id, v_reason, p_actor);
      ELSIF p_entity = 'ingredient_function' THEN
        v_preview := preview_ingredient_function(v_state->>'label', p_operation, v_target->>'label');
        PERFORM curator_preview_errors(v_preview);
        IF p_operation = 'retire' AND (v_state#>>'{row,retired}')::BOOLEAN THEN RAISE EXCEPTION 'Already retired.'; END IF;
        IF p_operation = 'restore' AND NOT (v_state#>>'{row,retired}')::BOOLEAN THEN RAISE EXCEPTION 'Already active.'; END IF;
        v_affected := (v_preview->>'usage_count')::BIGINT;
        PERFORM change_ingredient_function(v_state->>'label', p_operation, v_target->>'label', p_actor, v_reason, v_preview);
      ELSE
        v_preview := preview_brand_merge(v_id, p_target);
        PERFORM curator_preview_errors(v_preview);
        v_affected := jsonb_array_length(v_preview#>'{source,products}');
        PERFORM merge_brands(v_id, p_target, p_actor, v_reason, v_preview);
      END IF;
    EXCEPTION WHEN OTHERS THEN v_error := SQLERRM;
    END;
    v_results := v_results || jsonb_build_array(jsonb_build_object('id', v_id, 'label', coalesce(v_state->>'label', v_id::TEXT), 'ok', v_error IS NULL, 'error', v_error, 'affected', v_affected, 'hash', v_hash));
  END LOOP;
  RETURN v_results;
END;
$$;

CREATE OR REPLACE FUNCTION preview_curator_bulk(p_entity TEXT, p_operation TEXT, p_ids UUID[], p_target UUID, p_actor TEXT, p_reason TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_items JSONB;
BEGIN
  PERFORM assert_curator_or_service();
  BEGIN
    v_items := curator_bulk_run(p_entity, p_operation, p_ids, p_target, p_actor, p_reason, NULL);
    RAISE EXCEPTION USING ERRCODE = 'ZX001';
  EXCEPTION WHEN SQLSTATE 'ZX001' THEN NULL;
  END;
  RETURN jsonb_build_object('items', v_items,
    'expected', (SELECT coalesce(jsonb_object_agg(i->>'id', i->>'hash'), '{}') FROM jsonb_array_elements(v_items) i WHERE i->>'hash' IS NOT NULL));
END;
$$;

CREATE OR REPLACE FUNCTION apply_curator_bulk(p_entity TEXT, p_operation TEXT, p_ids UUID[], p_target UUID, p_actor TEXT, p_reason TEXT, p_expected JSONB)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  IF p_expected IS NULL OR jsonb_typeof(p_expected) <> 'object' THEN RAISE EXCEPTION 'preview the bulk change first'; END IF;
  RETURN jsonb_build_object('items', curator_bulk_run(p_entity, p_operation, p_ids, p_target, p_actor, p_reason, p_expected));
END;
$$;

DO $$
DECLARE f TEXT;
BEGIN
  FOREACH f IN ARRAY ARRAY[
    'curator_row_matches(TEXT,TEXT,UUID,TEXT[],JSONB)', 'curator_restore_row(TEXT,TEXT,UUID,TEXT[],JSONB)', 'curator_rename_function_assignments(TEXT,TEXT)',
    'curator_undo_plan(UUID)', 'preview_curator_undo(UUID[])', 'undo_curator_change(UUID,TEXT,TEXT)',
    'curator_bulk_state(TEXT,UUID)', 'curator_preview_errors(JSONB)', 'curator_bulk_run(TEXT,TEXT,UUID[],UUID,TEXT,TEXT,JSONB)',
    'preview_curator_bulk(TEXT,TEXT,UUID[],UUID,TEXT,TEXT)', 'apply_curator_bulk(TEXT,TEXT,UUID[],UUID,TEXT,TEXT,JSONB)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f);
  END LOOP;
END;
$$;

NOTIFY pgrst, 'reload schema';
