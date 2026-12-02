ALTER TABLE ingredients ADD COLUMN IF NOT EXISTS merged_into_id UUID REFERENCES ingredients(id);
ALTER TABLE brands ADD COLUMN IF NOT EXISTS retired BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE brands ADD COLUMN IF NOT EXISTS retired_at TIMESTAMPTZ;
ALTER TABLE brands ADD COLUMN IF NOT EXISTS retired_reason TEXT;
ALTER TABLE brands ADD COLUMN IF NOT EXISTS merged_into_id UUID REFERENCES brands(id);
ALTER TABLE ingredient_function_catalog_entries ADD COLUMN IF NOT EXISTS id UUID NOT NULL DEFAULT gen_random_uuid();
CREATE UNIQUE INDEX IF NOT EXISTS ingredient_function_catalog_entries_id_key ON ingredient_function_catalog_entries(id);
ALTER TABLE ingredient_function_catalog_entries ADD COLUMN IF NOT EXISTS retired BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE ingredient_function_catalog_entries ADD COLUMN IF NOT EXISTS retired_at TIMESTAMPTZ;
ALTER TABLE ingredient_function_catalog_entries ADD COLUMN IF NOT EXISTS retired_reason TEXT;
ALTER TABLE ingredient_function_catalog_entries ADD COLUMN IF NOT EXISTS merged_into_slug TEXT REFERENCES ingredient_function_catalog_entries(slug) ON UPDATE CASCADE;
DROP FUNCTION IF EXISTS merge_duplicate_ingredients(TEXT, TEXT, TEXT);

CREATE OR REPLACE FUNCTION curator_reason(p_reason TEXT)
RETURNS TEXT LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  IF length(trim(coalesce(p_reason, ''))) < 10 THEN RAISE EXCEPTION 'reason must be at least 10 characters'; END IF;
  RETURN trim(p_reason);
END;
$$;

CREATE OR REPLACE FUNCTION ingredient_function_catalog()
RETURNS TEXT[] LANGUAGE sql STABLE PARALLEL SAFE SET search_path = public AS $$
  SELECT ARRAY(SELECT slug FROM ingredient_function_catalog_entries WHERE NOT retired ORDER BY slug);
$$;
CREATE OR REPLACE FUNCTION ingredient_functions_are_valid(function_values TEXT[])
RETURNS BOOLEAN LANGUAGE sql STABLE PARALLEL SAFE SET search_path = public AS $$
  SELECT coalesce(bool_and(value IS NOT NULL AND EXISTS (SELECT 1 FROM ingredient_function_catalog_entries WHERE slug = value)), true) FROM unnest(function_values) value;
$$;

CREATE OR REPLACE FUNCTION guard_function_assignments()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_existing TEXT[] := '{}';
BEGIN
  IF TG_OP = 'UPDATE' THEN v_existing := OLD.functions; ELSE SELECT functions INTO v_existing FROM ingredient_information WHERE ingredient_id = NEW.ingredient_id; v_existing := coalesce(v_existing, '{}'); END IF;
  IF EXISTS (SELECT 1 FROM unnest(NEW.functions) f JOIN ingredient_function_catalog_entries c ON c.slug = f
    WHERE c.retired AND NOT f = ANY(v_existing)
      AND NOT (pg_trigger_depth() > 1 AND EXISTS (SELECT 1 FROM ingredients s JOIN ingredient_information i ON i.ingredient_id = s.id
        WHERE s.merged_into_id = NEW.ingredient_id AND f = ANY(i.functions)))) THEN
    RAISE EXCEPTION 'retired functions cannot be newly assigned';
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS guard_function_assignments ON ingredient_information;
CREATE TRIGGER guard_function_assignments BEFORE INSERT OR UPDATE OF functions ON ingredient_information FOR EACH ROW EXECUTE FUNCTION guard_function_assignments();

CREATE OR REPLACE FUNCTION guard_merged_ingredient()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NEW.merged_into_id IS NOT NULL AND NOT NEW.retired THEN RAISE EXCEPTION 'merged ingredients cannot be restored; use the survivor'; END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS guard_merged_ingredient ON ingredients;
CREATE TRIGGER guard_merged_ingredient BEFORE UPDATE ON ingredients FOR EACH ROW EXECUTE FUNCTION guard_merged_ingredient();

CREATE OR REPLACE FUNCTION curator_ingredient_snapshot(p_id UUID)
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  RETURN jsonb_build_object(
    'ingredient', (SELECT to_jsonb(i) FROM ingredients i WHERE id = p_id),
    'information', (SELECT to_jsonb(i) FROM ingredient_information i WHERE ingredient_id = p_id),
    'writeup', (SELECT to_jsonb(i) FROM ingredient_writeups i WHERE ingredient_id = p_id),
    'aliases', coalesce((SELECT jsonb_agg(to_jsonb(a) ORDER BY alias, language, id) FROM ingredient_aliases a WHERE ingredient_id = p_id), '[]'),
    'product_lines', coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY product_id, position, id) FROM product_ingredients x WHERE ingredient_id = p_id), '[]'),
    'submission_tokens', coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY id) FROM submission_tokens x WHERE matched_ingredient_id = p_id), '[]'),
    'enrichment', (SELECT to_jsonb(q) FROM ingredient_enrichment_queue q WHERE ingredient_id = p_id));
END;
$$;

CREATE OR REPLACE FUNCTION preview_ingredient_merge(p_source UUID, p_target UUID)
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_source JSONB; v_target JSONB; v_errors TEXT[] := '{}'; v_fields JSONB; v_lines JSONB;
BEGIN
  PERFORM assert_curator_or_service();
  v_source := curator_ingredient_snapshot(p_source); v_target := curator_ingredient_snapshot(p_target);
  IF p_source = p_target THEN v_errors := array_append(v_errors, 'source and target must differ'); END IF;
  IF v_source->'ingredient' = 'null' OR v_target->'ingredient' = 'null' THEN v_errors := array_append(v_errors, 'source or target ingredient not found'); END IF;
  IF EXISTS (WITH RECURSIVE chain AS (SELECT id, merged_into_id FROM ingredients WHERE id = p_target UNION SELECT i.id, i.merged_into_id FROM ingredients i JOIN chain c ON i.id = c.merged_into_id) SELECT 1 FROM chain WHERE id = p_source) AND p_source <> p_target THEN
    v_errors := array_append(v_errors, 'circular ingredient merge');
  END IF;
  IF (v_source#>>'{ingredient,retired}')::BOOLEAN OR (v_target#>>'{ingredient,retired}')::BOOLEAN THEN v_errors := array_append(v_errors, 'source and target must be active'); END IF;
  IF EXISTS (SELECT 1 FROM ingredient_aliases a JOIN ingredients i ON i.id = a.ingredient_id WHERE NOT i.retired AND i.id NOT IN (p_source, p_target) AND a.normalized_alias = inci_normalize(v_source#>>'{ingredient,inci_name}')) THEN
    v_errors := array_append(v_errors, 'source INCI name conflicts with an alias of another active ingredient; resolve the alias conflict first');
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('source_line', to_jsonb(s), 'product_name', (SELECT name FROM products WHERE id = s.product_id), 'target_lines',
    coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY position, id) FROM product_ingredients t WHERE t.product_id = s.product_id AND t.ingredient_id = p_target), '[]'),
    'kept_line_id', (SELECT id FROM product_ingredients t WHERE t.product_id = s.product_id AND t.ingredient_id IN (p_source, p_target) ORDER BY position, id LIMIT 1),
    'resolution', 'Keep earliest position; preserve all original lines and label tokens in audit') ORDER BY s.product_id, s.position), '[]') INTO v_lines FROM product_ingredients s WHERE ingredient_id = p_source;
  SELECT coalesce(jsonb_agg(jsonb_build_object('section', section, 'field', field, 'source', value, 'target', v_target->section->field,
    'resolution', CASE WHEN coalesce(v_target->section->field, 'null') IN ('null', '""', '[]', '{}') THEN 'copy source' WHEN jsonb_typeof(value) = 'object' THEN 'keep target content; fill empty fields from source' ELSE 'keep target' END) ORDER BY section, field), '[]') INTO v_fields
    FROM unnest(ARRAY['information','writeup']) section CROSS JOIN LATERAL jsonb_each(coalesce(nullif(v_source->section, 'null'), '{}')) f(field, value)
    WHERE field NOT IN ('id','ingredient_id','created_at','updated_at') AND value NOT IN ('null', '""', '[]', '{}');
  RETURN jsonb_build_object('source', v_source, 'target', v_target, 'errors', to_jsonb(v_errors), 'product_lines', v_lines, 'fields', v_fields,
    'source_name_alias', v_source#>>'{ingredient,inci_name}',
    'alias_conflicts', coalesce((SELECT jsonb_agg(jsonb_build_object('alias', a.alias, 'other_ingredient', i.inci_name)) FROM ingredient_aliases a JOIN ingredient_aliases other ON other.normalized_alias = a.normalized_alias JOIN ingredients i ON i.id = other.ingredient_id WHERE a.ingredient_id = p_source AND i.id NOT IN (p_source, p_target) AND NOT i.retired), '[]'),
    'aliases', coalesce((SELECT jsonb_agg(jsonb_build_object('alias', a.alias, 'language', a.language, 'resolution', CASE WHEN EXISTS
      (SELECT 1 FROM ingredient_aliases t WHERE t.ingredient_id = p_target AND t.alias = a.alias AND t.language = a.language) THEN 'skip duplicate' ELSE 'move' END) ORDER BY a.alias, a.language) FROM ingredient_aliases a WHERE ingredient_id = p_source), '[]'));
END;
$$;

CREATE OR REPLACE FUNCTION merge_ingredients(p_source UUID, p_target UUID, p_actor TEXT, p_reason TEXT, p_expected JSONB)
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_preview JSONB; v_after JSONB; v_reason TEXT; v_error TEXT; v_product UUID; v_keep UUID; v_name TEXT;
BEGIN
  PERFORM assert_curator_or_service(); v_reason := curator_reason(p_reason);
  LOCK TABLE ingredients, ingredient_information, ingredient_writeups, ingredient_aliases, product_ingredients, submission_tokens, ingredient_enrichment_queue IN SHARE ROW EXCLUSIVE MODE;
  v_preview := preview_ingredient_merge(p_source, p_target);
  IF jsonb_array_length(v_preview->'errors') > 0 THEN RAISE EXCEPTION '%', v_preview->'errors'; END IF;
  IF p_expected IS NULL OR p_expected IS DISTINCT FROM v_preview THEN RAISE EXCEPTION 'merge preview changed; preview again'; END IF;
  UPDATE ingredients SET retired = true, retired_at = now(), retired_reason = v_reason, merged_into_id = p_target WHERE id = p_source;
  FOR v_product IN SELECT DISTINCT product_id FROM product_ingredients WHERE ingredient_id = p_source LOOP
    SELECT id INTO v_keep FROM product_ingredients WHERE product_id = v_product AND ingredient_id IN (p_source,p_target) ORDER BY position, id LIMIT 1;
    DELETE FROM product_ingredients WHERE product_id = v_product AND ingredient_id IN (p_source,p_target) AND id <> v_keep;
    UPDATE product_ingredients SET ingredient_id = p_target WHERE id = v_keep;
    UPDATE products SET updated_at = now() WHERE id = v_product;
  END LOOP;
  DELETE FROM ingredient_aliases s WHERE s.ingredient_id = p_source AND EXISTS (SELECT 1 FROM ingredient_aliases t WHERE t.ingredient_id = p_target AND t.alias = s.alias AND t.language = s.language);
  UPDATE ingredient_aliases SET ingredient_id = p_target WHERE ingredient_id = p_source;
  SELECT inci_name INTO v_name FROM ingredients WHERE id = p_source;
  IF EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = 'ingredient_aliases'::regclass AND attname = 'normalized_alias' AND attgenerated <> '') THEN
    INSERT INTO ingredient_aliases(ingredient_id, alias, alias_type, language, source) VALUES (p_target, v_name, 'synonym', 'en', 'manual') ON CONFLICT (ingredient_id, alias, language) DO NOTHING;
  ELSE
    INSERT INTO ingredient_aliases(ingredient_id, alias, normalized_alias, alias_type, language, source) VALUES (p_target, v_name, inci_normalize(v_name), 'synonym', 'en', 'manual') ON CONFLICT (ingredient_id, alias, language) DO NOTHING;
  END IF;
  UPDATE submission_tokens SET matched_ingredient_id = p_target WHERE matched_ingredient_id = p_source;
  UPDATE ingredient_enrichment_queue SET status = 'skipped', claim_id = NULL, locked_at = NULL, anthropic_batch_id = NULL, review_reason = 'Merged into ' || p_target::TEXT WHERE ingredient_id = p_source;
  v_after := jsonb_build_object('source', curator_ingredient_snapshot(p_source), 'target', curator_ingredient_snapshot(p_target));
  INSERT INTO curator_audit(entity_type, entity_id, action, actor, before, after, reason) VALUES
    ('ingredient', p_source, 'merge', coalesce(p_actor, 'service'), v_preview, v_after, v_reason),
    ('ingredient', p_target, 'merge_into', coalesce(p_actor, 'service'), v_preview, v_after, v_reason);
  RETURN p_target;
EXCEPTION WHEN unique_violation THEN GET STACKED DIAGNOSTICS v_error = CONSTRAINT_NAME; RAISE EXCEPTION 'ingredient merge conflicts with unique constraint %', v_error;
END;
$$;

CREATE OR REPLACE FUNCTION preview_ingredient_function(p_source TEXT, p_operation TEXT, p_target TEXT DEFAULT NULL)
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_errors TEXT[] := '{}'; v_source ingredient_function_catalog_entries%ROWTYPE; v_target ingredient_function_catalog_entries%ROWTYPE;
BEGIN
  PERFORM assert_curator_or_service();
  SELECT * INTO v_source FROM ingredient_function_catalog_entries WHERE slug = p_source;
  IF NOT FOUND THEN v_errors := array_append(v_errors, 'source function not found'); END IF;
  IF p_operation NOT IN ('rename','merge','retire','restore') OR p_operation IS NULL THEN v_errors := array_append(v_errors, 'invalid function operation'); END IF;
  IF p_operation IN ('rename','merge') THEN
    IF p_target IS NULL OR length(p_target) NOT BETWEEN 1 AND 64 OR p_target !~ '^[a-z][a-z0-9_]*$' OR p_target ~ '_$|__' THEN v_errors := array_append(v_errors, 'invalid function slug'); END IF;
    IF p_target = p_source THEN v_errors := array_append(v_errors, 'source and target must differ'); END IF;
    SELECT * INTO v_target FROM ingredient_function_catalog_entries WHERE slug = p_target;
    IF p_operation = 'rename' AND FOUND THEN v_errors := array_append(v_errors, 'function slug already exists'); END IF;
    IF p_operation = 'merge' THEN
      IF v_target.slug IS NULL THEN v_errors := array_append(v_errors, 'target function not found'); END IF;
      IF EXISTS (WITH RECURSIVE chain AS (SELECT slug, merged_into_slug FROM ingredient_function_catalog_entries WHERE slug = p_target UNION SELECT i.slug, i.merged_into_slug FROM ingredient_function_catalog_entries i JOIN chain c ON i.slug = c.merged_into_slug) SELECT 1 FROM chain WHERE slug = p_source) AND p_source <> p_target THEN v_errors := array_append(v_errors, 'circular function merge'); END IF;
      IF v_target.retired THEN v_errors := array_append(v_errors, 'target function is retired'); END IF;
    END IF;
  END IF;
  IF p_operation IN ('rename','merge') AND v_source.retired THEN v_errors := array_append(v_errors, 'source function is retired'); END IF;
  IF p_operation = 'restore' AND v_source.merged_into_slug IS NOT NULL THEN v_errors := array_append(v_errors, 'merged functions cannot be restored'); END IF;
  RETURN jsonb_build_object('source', to_jsonb(v_source), 'target', to_jsonb(v_target), 'operation', p_operation, 'requested_target', p_target, 'errors', to_jsonb(v_errors),
    'usage_count', (SELECT count(*) FROM ingredient_information WHERE p_source = ANY(functions)),
    'ingredients', coalesce((SELECT jsonb_agg(to_jsonb(i) ORDER BY ingredient_id) FROM ingredient_information i WHERE p_source = ANY(functions)), '[]'),
    'proposals', coalesce((SELECT jsonb_agg(to_jsonb(q) ORDER BY ingredient_id) FROM ingredient_enrichment_queue q WHERE proposal->'functions' ? p_source), '[]'),
    'suggestion', 'Prefer merging a used function; retirement preserves existing assignments but prevents new ones');
END;
$$;

CREATE OR REPLACE FUNCTION change_ingredient_function(p_source TEXT, p_operation TEXT, p_target TEXT, p_actor TEXT, p_reason TEXT, p_expected JSONB)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_before JSONB; v_after JSONB; v_reason TEXT; v_id UUID; v_target_id UUID;
BEGIN
  PERFORM assert_curator_or_service(); v_reason := curator_reason(p_reason);
  LOCK TABLE ingredient_function_catalog_entries, ingredient_information, ingredient_enrichment_queue IN SHARE ROW EXCLUSIVE MODE;
  v_before := preview_ingredient_function(p_source, p_operation, p_target);
  IF jsonb_array_length(v_before->'errors') > 0 THEN RAISE EXCEPTION '%', v_before->'errors'; END IF;
  IF p_expected IS NULL OR p_expected IS DISTINCT FROM v_before THEN RAISE EXCEPTION 'function preview changed; preview again'; END IF;
  v_id := (v_before#>>'{source,id}')::UUID; v_target_id := (v_before#>>'{target,id}')::UUID;
  IF p_operation = 'rename' THEN
    UPDATE ingredient_function_catalog_entries SET slug = p_target WHERE slug = p_source;
  ELSIF p_operation = 'merge' THEN
    UPDATE ingredient_function_catalog_entries SET retired = true, retired_at = now(), retired_reason = v_reason, merged_into_slug = p_target WHERE slug = p_source;
  ELSIF p_operation = 'retire' THEN
    UPDATE ingredient_function_catalog_entries SET retired = true, retired_at = now(), retired_reason = v_reason WHERE slug = p_source;
  ELSE
    UPDATE ingredient_function_catalog_entries SET retired = false, retired_at = NULL, retired_reason = NULL WHERE slug = p_source;
  END IF;
  IF p_operation IN ('rename','merge') THEN
    UPDATE ingredient_information SET functions = ARRAY(SELECT f FROM (SELECT CASE WHEN f = p_source THEN p_target ELSE f END AS f, min(ord) AS ord FROM unnest(functions) WITH ORDINALITY a(f,ord) GROUP BY CASE WHEN f = p_source THEN p_target ELSE f END) d ORDER BY ord) WHERE p_source = ANY(functions);
    UPDATE ingredient_enrichment_queue SET proposal = jsonb_set(proposal, '{functions}',
      (SELECT coalesce(jsonb_agg(f ORDER BY ord), '[]') FROM (SELECT CASE WHEN f = p_source THEN p_target ELSE f END AS f, min(ord) AS ord FROM jsonb_array_elements_text(proposal->'functions') WITH ORDINALITY a(f,ord) GROUP BY CASE WHEN f = p_source THEN p_target ELSE f END) d)) WHERE proposal->'functions' ? p_source;
  END IF;
  v_after := jsonb_build_object('target_entry', (SELECT to_jsonb(c) FROM ingredient_function_catalog_entries c WHERE id = v_target_id), 'entry', (SELECT to_jsonb(c) FROM ingredient_function_catalog_entries c WHERE id = v_id),
    'ingredients', coalesce((SELECT jsonb_agg(to_jsonb(i) ORDER BY ingredient_id) FROM ingredient_information i WHERE ingredient_id IN (SELECT (value->>'ingredient_id')::UUID FROM jsonb_array_elements(v_before->'ingredients'))), '[]'),
    'proposals', coalesce((SELECT jsonb_agg(to_jsonb(q) ORDER BY ingredient_id) FROM ingredient_enrichment_queue q WHERE ingredient_id IN (SELECT (value->>'ingredient_id')::UUID FROM jsonb_array_elements(v_before->'proposals'))), '[]'));
  INSERT INTO curator_audit(entity_type, entity_id, action, actor, before, after, reason) VALUES ('ingredient_function', v_id, p_operation, coalesce(p_actor, 'service'), v_before, v_after, v_reason);
  IF p_operation = 'merge' THEN INSERT INTO curator_audit(entity_type, entity_id, action, actor, before, after, reason) VALUES ('ingredient_function', v_target_id, 'merge_into', coalesce(p_actor, 'service'), v_before, v_after, v_reason); END IF;
END;
$$;

CREATE OR REPLACE FUNCTION rename_ingredient_function(p_source TEXT, p_target TEXT, p_actor TEXT, p_reason TEXT, p_expected JSONB)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  PERFORM change_ingredient_function(p_source, 'rename', p_target, p_actor, p_reason, p_expected);
END;
$$;

CREATE OR REPLACE FUNCTION merge_ingredient_function(p_source TEXT, p_target TEXT, p_actor TEXT, p_reason TEXT, p_expected JSONB)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  PERFORM change_ingredient_function(p_source, 'merge', p_target, p_actor, p_reason, p_expected);
END;
$$;

CREATE OR REPLACE FUNCTION retire_ingredient_function(p_source TEXT, p_actor TEXT, p_reason TEXT, p_expected JSONB)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  PERFORM change_ingredient_function(p_source, 'retire', NULL, p_actor, p_reason, p_expected);
END;
$$;

CREATE OR REPLACE FUNCTION restore_ingredient_function(p_source TEXT, p_actor TEXT, p_reason TEXT, p_expected JSONB)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  PERFORM change_ingredient_function(p_source, 'restore', NULL, p_actor, p_reason, p_expected);
END;
$$;

DROP POLICY IF EXISTS public_read_brands ON brands;
CREATE POLICY public_read_brands ON brands FOR SELECT USING (NOT retired);

CREATE OR REPLACE FUNCTION guard_active_brand()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_seen UUID[] := '{}'; v_next UUID;
BEGIN
  IF TG_OP = 'UPDATE' THEN IF NEW.brand_id = OLD.brand_id THEN RETURN NEW; END IF; END IF;
  WHILE EXISTS (SELECT 1 FROM brands WHERE id = NEW.brand_id AND retired) LOOP
    IF NEW.brand_id = ANY(v_seen) THEN RAISE EXCEPTION 'circular brand merge'; END IF;
    v_seen := array_append(v_seen, NEW.brand_id);
    SELECT merged_into_id INTO v_next FROM brands WHERE id = NEW.brand_id;
    IF v_next IS NULL THEN RAISE EXCEPTION 'brand is retired; use its survivor'; END IF;
    NEW.brand_id := v_next;
  END LOOP;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS guard_active_brand ON products;
CREATE TRIGGER guard_active_brand BEFORE INSERT OR UPDATE OF brand_id ON products FOR EACH ROW EXECUTE FUNCTION guard_active_brand();

CREATE OR REPLACE FUNCTION update_brand(p_id UUID, p_name TEXT, p_slug TEXT, p_actor TEXT, p_reason TEXT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_before JSONB; v_after JSONB; v_reason TEXT;
BEGIN
  PERFORM assert_curator_or_service(); v_reason := curator_reason(p_reason);
  LOCK TABLE brands IN SHARE ROW EXCLUSIVE MODE;
  SELECT to_jsonb(b) INTO v_before FROM brands b WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'brand not found'; END IF;
  IF (v_before->>'retired')::BOOLEAN THEN RAISE EXCEPTION 'brand is retired'; END IF;
  IF nullif(trim(p_name), '') IS NULL OR nullif(trim(p_slug), '') IS NULL THEN RAISE EXCEPTION 'brand name and slug must not be blank'; END IF;
  IF EXISTS (SELECT 1 FROM brands WHERE id <> p_id AND upper(trim(name)) = upper(trim(p_name))) THEN RAISE EXCEPTION 'brand name already exists'; END IF;
  IF EXISTS (SELECT 1 FROM brands WHERE id <> p_id AND slug = trim(p_slug)) THEN RAISE EXCEPTION 'brand slug already exists'; END IF;
  INSERT INTO brand_product_domains(normalized_brand_name, domain)
    SELECT upper(trim(p_name)), domain FROM brand_product_domains WHERE normalized_brand_name = v_before->>'normalized' ON CONFLICT DO NOTHING;
  UPDATE brands SET name = trim(p_name), slug = trim(p_slug) WHERE id = p_id RETURNING to_jsonb(brands) INTO v_after;
  IF v_before = v_after THEN RETURN; END IF;
  INSERT INTO curator_audit(entity_type, entity_id, action, actor, before, after, reason) VALUES ('brand', p_id, 'update', coalesce(p_actor,'service'), v_before, v_after, v_reason);
END;
$$;

CREATE OR REPLACE FUNCTION curator_brand_snapshot(p_id UUID)
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  RETURN jsonb_build_object('brand', (SELECT to_jsonb(b) FROM brands b WHERE id = p_id),
    'products', coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY id) FROM products p WHERE brand_id = p_id), '[]'),
    'domains', coalesce((SELECT jsonb_agg(to_jsonb(d) ORDER BY id) FROM brand_product_domains d WHERE normalized_brand_name = (SELECT normalized FROM brands WHERE id = p_id)), '[]'));
END;
$$;

CREATE OR REPLACE FUNCTION preview_brand_merge(p_source UUID, p_target UUID)
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_source JSONB; v_target JSONB; v_errors TEXT[] := '{}'; v_conflicts JSONB;
BEGIN
  PERFORM assert_curator_or_service(); v_source := curator_brand_snapshot(p_source); v_target := curator_brand_snapshot(p_target);
  IF p_source = p_target THEN v_errors := array_append(v_errors,'source and target must differ'); END IF;
  IF v_source->'brand' = 'null' OR v_target->'brand' = 'null' THEN v_errors := array_append(v_errors,'source or target brand not found'); END IF;
  IF EXISTS (WITH RECURSIVE chain AS (SELECT id, merged_into_id FROM brands WHERE id = p_target UNION SELECT b.id, b.merged_into_id FROM brands b JOIN chain c ON b.id = c.merged_into_id) SELECT 1 FROM chain WHERE id = p_source) AND p_source <> p_target THEN v_errors := array_append(v_errors,'circular brand merge'); END IF;
  IF (v_source#>>'{brand,retired}')::BOOLEAN OR (v_target#>>'{brand,retired}')::BOOLEAN THEN v_errors := array_append(v_errors,'source and target brands must be active'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('source_id',s.id,'target_id',t.id,'name',s.name) ORDER BY s.id), '[]') INTO v_conflicts FROM products s JOIN products t ON lower(s.name) = lower(t.name) WHERE s.brand_id = p_source AND t.brand_id = p_target;
  IF jsonb_array_length(v_conflicts) > 0 THEN v_errors := array_append(v_errors, 'product name conflicts: ' || (SELECT string_agg(value->>'name', ', ' ORDER BY value->>'name') FROM jsonb_array_elements(v_conflicts))); END IF;
  RETURN jsonb_build_object('source',v_source,'target',v_target,'conflicts',v_conflicts,'errors',to_jsonb(v_errors));
END;
$$;

CREATE OR REPLACE FUNCTION merge_brands(p_source UUID, p_target UUID, p_actor TEXT, p_reason TEXT, p_expected JSONB)
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_before JSONB; v_after JSONB; v_reason TEXT; v_error TEXT;
BEGIN
  PERFORM assert_curator_or_service(); v_reason := curator_reason(p_reason);
  LOCK TABLE brands, products, brand_product_domains IN SHARE ROW EXCLUSIVE MODE;
  v_before := preview_brand_merge(p_source,p_target);
  IF jsonb_array_length(v_before->'errors') > 0 THEN RAISE EXCEPTION '%',v_before->'errors'; END IF;
  IF p_expected IS NULL OR p_expected IS DISTINCT FROM v_before THEN RAISE EXCEPTION 'brand preview changed; preview again'; END IF;
  UPDATE products SET brand_id = p_target, updated_at = now() WHERE brand_id = p_source;
  INSERT INTO brand_product_domains(normalized_brand_name,domain) SELECT v_before#>>'{target,brand,normalized}',domain FROM brand_product_domains WHERE normalized_brand_name = v_before#>>'{source,brand,normalized}' ON CONFLICT DO NOTHING;
  UPDATE brands SET retired = true, retired_at = now(), retired_reason = v_reason, merged_into_id = p_target WHERE id = p_source;
  v_after := jsonb_build_object('source',curator_brand_snapshot(p_source),'target',curator_brand_snapshot(p_target));
  INSERT INTO curator_audit(entity_type,entity_id,action,actor,before,after,reason) VALUES
    ('brand',p_source,'merge',coalesce(p_actor,'service'),v_before,v_after,v_reason),
    ('brand',p_target,'merge_into',coalesce(p_actor,'service'),v_before,v_after,v_reason);
  RETURN p_target;
EXCEPTION WHEN unique_violation THEN GET STACKED DIAGNOSTICS v_error = CONSTRAINT_NAME; RAISE EXCEPTION 'brand merge conflicts with unique constraint %',v_error;
END;
$$;

CREATE OR REPLACE FUNCTION curator_function_catalog()
RETURNS TABLE(id UUID, slug TEXT, retired BOOLEAN, merged_into_slug TEXT, usage BIGINT)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  RETURN QUERY SELECT c.id, c.slug, c.retired, c.merged_into_slug, (SELECT count(*) FROM ingredient_information i WHERE c.slug = ANY(i.functions)) FROM ingredient_function_catalog_entries c ORDER BY c.slug;
END;
$$;

CREATE OR REPLACE FUNCTION curator_fill_content(p_target JSONB, p_source JSONB)
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE v_result JSONB := coalesce(p_target, 'null'); v_key TEXT; v_value JSONB;
BEGIN
  PERFORM assert_curator_or_service();
  IF v_result IN ('null', '""', '[]', '{}') THEN RETURN coalesce(p_source, p_target); END IF;
  IF jsonb_typeof(v_result) = 'object' AND jsonb_typeof(p_source) = 'object' THEN
    FOR v_key, v_value IN SELECT key, value FROM jsonb_each(p_source) LOOP
      v_result := jsonb_set(v_result, ARRAY[v_key], coalesce(curator_fill_content(v_result->v_key, v_value), 'null'));
    END LOOP;
  END IF;
  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION inherit_merged_ingredient_content()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  INSERT INTO ingredient_information(ingredient_id) VALUES (NEW.merged_into_id) ON CONFLICT DO NOTHING;
  UPDATE ingredient_information t SET rating = coalesce(t.rating, s.rating),
    functions = CASE WHEN cardinality(t.functions) = 0 THEN s.functions ELSE t.functions END,
    cosing_information = curator_fill_content(t.cosing_information, s.cosing_information)
    FROM ingredient_information s WHERE s.ingredient_id = NEW.id AND t.ingredient_id = NEW.merged_into_id;
  INSERT INTO ingredient_writeups(ingredient_id) SELECT NEW.merged_into_id FROM ingredient_writeups WHERE ingredient_id = NEW.id ON CONFLICT DO NOTHING;
  UPDATE ingredient_writeups t SET quick_facts = CASE WHEN cardinality(t.quick_facts) = 0 THEN s.quick_facts ELSE t.quick_facts END,
    summary = coalesce(nullif(trim(t.summary), ''), s.summary), details = coalesce(nullif(trim(t.details), ''), s.details),
    proof_articles = CASE WHEN t.proof_articles = '[]' THEN s.proof_articles ELSE t.proof_articles END,
    editorial_metadata = curator_fill_content(t.editorial_metadata, s.editorial_metadata)
    FROM ingredient_writeups s WHERE s.ingredient_id = NEW.id AND t.ingredient_id = NEW.merged_into_id;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS inherit_merged_ingredient_content ON ingredients;
CREATE TRIGGER inherit_merged_ingredient_content AFTER UPDATE OF merged_into_id ON ingredients FOR EACH ROW
  WHEN (OLD.merged_into_id IS NULL AND NEW.merged_into_id IS NOT NULL) EXECUTE FUNCTION inherit_merged_ingredient_content();

CREATE OR REPLACE FUNCTION curator_brand_survivor(p_name TEXT)
RETURNS UUID LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  RETURN (WITH RECURSIVE chain AS (
    SELECT id, retired, merged_into_id FROM brands WHERE normalized = upper(trim(p_name))
    UNION SELECT b.id, b.retired, b.merged_into_id FROM brands b JOIN chain c ON b.id = c.merged_into_id
  ) SELECT id FROM chain WHERE NOT retired AND merged_into_id IS NULL LIMIT 1);
END;
$$;

CREATE OR REPLACE FUNCTION find_product_by_identity(p_brand_name TEXT, p_product_name TEXT)
RETURNS TABLE(product_id UUID, product_name TEXT)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  RETURN QUERY SELECT p.id, p.name FROM products p
    WHERE p.brand_id = curator_brand_survivor(p_brand_name)
      AND regexp_replace(inci_normalize(trim(p.name)), '[[:space:]]+', ' ', 'g') = regexp_replace(inci_normalize(trim(p_product_name)), '[[:space:]]+', ' ', 'g')
    ORDER BY p.id LIMIT 1;
END;
$$;

CREATE OR REPLACE FUNCTION guard_ingredient_reference()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_id UUID; v_next UUID; v_seen UUID[] := '{}';
BEGIN
  IF TG_TABLE_NAME = 'submission_tokens' THEN v_id := NEW.matched_ingredient_id; ELSE v_id := NEW.ingredient_id; END IF;
  WHILE EXISTS (SELECT 1 FROM ingredients WHERE id = v_id AND retired) LOOP
    IF v_id = ANY(v_seen) THEN RAISE EXCEPTION 'circular ingredient merge'; END IF;
    v_seen := array_append(v_seen, v_id);
    SELECT merged_into_id INTO v_next FROM ingredients WHERE id = v_id;
    IF v_next IS NULL THEN RAISE EXCEPTION 'ingredient is retired; choose an active ingredient'; END IF;
    v_id := v_next;
  END LOOP;
  IF TG_TABLE_NAME = 'submission_tokens' THEN NEW.matched_ingredient_id := v_id; ELSE NEW.ingredient_id := v_id; END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS guard_ingredient_reference ON product_ingredients;
CREATE TRIGGER guard_ingredient_reference BEFORE INSERT OR UPDATE OF ingredient_id ON product_ingredients FOR EACH ROW EXECUTE FUNCTION guard_ingredient_reference();
DROP TRIGGER IF EXISTS guard_ingredient_reference ON submission_tokens;
CREATE TRIGGER guard_ingredient_reference BEFORE INSERT OR UPDATE OF matched_ingredient_id ON submission_tokens FOR EACH ROW EXECUTE FUNCTION guard_ingredient_reference();

CREATE OR REPLACE FUNCTION apply_product_submission(
  p_id    UUID,
  p_actor TEXT DEFAULT NULL
)
RETURNS TEXT
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  s              product_submissions%ROWTYPE;
  v_actor        TEXT;
  v_formula_ingredient_ids UUID[];
  v_existing     UUID;
  v_same_identity UUID;
  v_brand_id     UUID;
  v_brand_norm   TEXT;
  v_brand_slug   TEXT;
  v_product_id   UUID := gen_random_uuid();
  v_product_slug TEXT;
  v_ingredient   UUID;
  v_slug         TEXT;
  v_position     INTEGER := 0;
  v_was_created  BOOLEAN;
  v_cosing       JSONB;
  t              RECORD;
BEGIN
  PERFORM assert_curator_or_service();
  v_actor := coalesce(p_actor, auth.uid()::text, 'service');

  SELECT * INTO s FROM product_submissions WHERE id = p_id FOR UPDATE;
  IF s.id IS NULL THEN
    RAISE EXCEPTION 'submission % not found', p_id;
  END IF;
  IF s.status NOT IN ('decision_ready', 'pending_human') THEN
    RAISE EXCEPTION 'submission % is not apply-eligible: %', p_id, s.status;
  END IF;
  IF EXISTS (
    SELECT 1 FROM submission_tokens
    WHERE submission_id = p_id
      AND resolution IN ('unresolved', 'pending_human', 'unmatched_keep')
  ) THEN
    RAISE EXCEPTION 'submission % has unresolved tokens', p_id;
  END IF;
  IF EXISTS (
    SELECT 1 FROM submission_tokens
    WHERE submission_id = p_id
      AND resolution = 'matched'
      AND matched_ingredient_id IS NULL
  ) THEN
    RAISE EXCEPTION 'submission % has a matched token without an ingredient', p_id;
  END IF;
  IF EXISTS (
    SELECT 1 FROM submission_tokens
    WHERE submission_id = p_id
      AND resolution = 'new_ingredient'
      AND nullif(trim(canonical_name), '') IS NULL
  ) THEN
    RAISE EXCEPTION 'submission % has a new ingredient without a canonical name', p_id;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM submission_tokens
    WHERE submission_id = p_id AND resolution <> 'junk'
  ) THEN
    UPDATE product_submissions
    SET status = 'pending_human', locked_at = NULL
    WHERE id = p_id;
    INSERT INTO submission_audit (submission_id, action, actor, payload)
    VALUES (p_id, 'pending_human', v_actor,
            jsonb_build_object('trigger', 'all_tokens_junk'));
    RETURN 'pending_human';
  END IF;

  s.brand_name := coalesce((SELECT name FROM brands WHERE id = curator_brand_survivor(s.brand_name)), s.brand_name);
  v_brand_norm := upper(trim(s.brand_name));
  PERFORM pg_advisory_xact_lock(hashtext(
    'product:' || v_brand_norm || '|'
    || regexp_replace(inci_normalize(trim(s.product_name)), '[[:space:]]+', ' ', 'g')
  ));

  SELECT array_agg(coalesce(st.matched_ingredient_id, i.id) ORDER BY st.position)
  INTO v_formula_ingredient_ids
  FROM submission_tokens st
  LEFT JOIN ingredients i
    ON st.resolution = 'new_ingredient'
   AND i.normalized_name = inci_normalize(st.canonical_name)
  WHERE st.submission_id = p_id AND st.resolution <> 'junk';

  IF array_position(v_formula_ingredient_ids, NULL) IS NULL THEN
    SELECT formula.product_id INTO v_existing
    FROM (
      SELECT
        pi.product_id,
        array_agg(pi.ingredient_id ORDER BY pi.position) AS ingredient_ids,
        bool_and(pi.ingredient_id IS NOT NULL) AS all_resolved
      FROM product_ingredients pi
      GROUP BY pi.product_id
    ) AS formula
    JOIN products p ON p.id = formula.product_id
    JOIN brands b ON b.id = p.brand_id
    WHERE formula.all_resolved
      AND formula.ingredient_ids = v_formula_ingredient_ids
      AND regexp_replace(inci_normalize(trim(p.name)), '[[:space:]]+', ' ', 'g')
          = regexp_replace(inci_normalize(trim(s.product_name)), '[[:space:]]+', ' ', 'g')
      AND upper(trim(b.name)) = upper(trim(s.brand_name))
    ORDER BY formula.product_id
    LIMIT 1;
  END IF;
  IF v_existing IS NOT NULL THEN
    UPDATE product_submissions
    SET status = 'duplicate', product_id = v_existing,
        processed_at = now(), locked_at = NULL
    WHERE id = p_id;
    INSERT INTO submission_audit (submission_id, action, actor, payload)
    VALUES (p_id, 'duplicate', v_actor,
            jsonb_build_object('existing_product_id', v_existing));
    RETURN 'duplicate';
  END IF;

  SELECT identity.product_id INTO v_same_identity
  FROM find_product_by_identity(s.brand_name, s.product_name) AS identity;
  IF v_same_identity IS NOT NULL
      AND (s.verification -> 'existing_product' ->> 'product_id')
          IS DISTINCT FROM v_same_identity::TEXT THEN
    UPDATE product_submissions
    SET status = 'pending_human', locked_at = NULL,
        verification = verification || jsonb_build_object(
          'verdict', 'same_name_different_formula',
          'existing_product', jsonb_build_object('product_id', v_same_identity))
    WHERE id = p_id;
    INSERT INTO submission_audit (submission_id, action, actor, payload)
    VALUES (p_id, 'pending_human', v_actor,
            jsonb_build_object('trigger', 'same_name_different_formula',
                               'product_id', v_same_identity));
    RETURN 'pending_human';
  END IF;

  SELECT b.id INTO v_brand_id FROM brands b WHERE b.normalized = v_brand_norm;
  IF v_brand_id IS NULL THEN
    v_brand_slug := regexp_replace(
      regexp_replace(lower(trim(s.brand_name)), '[^a-z0-9]+', '-', 'g'),
      '(^-|-$)', '', 'g');
    IF v_brand_slug = '' OR EXISTS (SELECT 1 FROM brands WHERE slug = v_brand_slug) THEN
      v_brand_slug := coalesce(nullif(v_brand_slug, ''), 'brand')
        || '-' || left(md5(v_brand_norm), 6);
    END IF;
    INSERT INTO brands (name, slug)
    VALUES (trim(s.brand_name), v_brand_slug)
    ON CONFLICT (normalized) DO NOTHING;
    SELECT b.id INTO v_brand_id FROM brands b WHERE b.normalized = v_brand_norm;
  END IF;

  FOR t IN
    SELECT * FROM submission_tokens
    WHERE submission_id = p_id AND resolution = 'new_ingredient'
    ORDER BY position
  LOOP
    v_was_created := false;
    v_cosing := '{}'::jsonb;
    PERFORM pg_advisory_xact_lock(
      hashtext('ingredient:' || inci_normalize(t.canonical_name))
    );
    SELECT i.id INTO v_ingredient
    FROM ingredients i
    WHERE i.normalized_name = inci_normalize(t.canonical_name);

    IF v_ingredient IS NULL THEN
      v_slug := regexp_replace(
        regexp_replace(lower(trim(t.canonical_name)), '[^a-z0-9]+', '-', 'g'),
        '(^-|-$)', '', 'g');
      IF v_slug = '' OR EXISTS (SELECT 1 FROM ingredients WHERE slug = v_slug) THEN
        v_slug := coalesce(nullif(v_slug, ''), 'ingredient')
          || '-' || left(md5(t.canonical_name), 6);
      END IF;
      INSERT INTO ingredients (inci_name, slug)
      VALUES (trim(t.canonical_name), v_slug)
      RETURNING id INTO v_ingredient;
      v_was_created := true;
    END IF;

    IF v_was_created THEN
      SELECT coalesce(e.value -> 'enrichment', '{}'::jsonb)
      INTO v_cosing
      FROM jsonb_array_elements(t.evidence) WITH ORDINALITY AS e(value, ordinal)
      WHERE e.value ->> 'source' = 'cosing'
        AND coalesce((e.value ->> 'found')::boolean, false)
      ORDER BY e.ordinal
      LIMIT 1;

      UPDATE ingredient_information
      SET cosing_information = cosing_information || coalesce(v_cosing, '{}'::jsonb),
          updated_at = now()
      WHERE ingredient_id = v_ingredient;

      INSERT INTO ingredient_writeups (ingredient_id, editorial_metadata)
      VALUES (v_ingredient, '{"status":"draft"}'::jsonb)
      ON CONFLICT (ingredient_id) DO NOTHING;

      INSERT INTO ingredient_enrichment_queue (ingredient_id)
      VALUES (v_ingredient)
      ON CONFLICT (ingredient_id) DO NOTHING;
    END IF;

    UPDATE submission_tokens
    SET matched_ingredient_id = v_ingredient, resolution = 'matched'
    WHERE id = t.id;

    IF inci_normalize(t.raw_token) <> inci_normalize(t.canonical_name) THEN
      INSERT INTO ingredient_aliases (ingredient_id, alias, alias_type, language, source)
      VALUES (v_ingredient, t.raw_token, 'synonym', 'en', 'user_submission')
      ON CONFLICT (ingredient_id, alias, language) DO NOTHING;
    END IF;
  END LOOP;

  FOR t IN
    SELECT st.*, i.normalized_name AS ingredient_norm
    FROM submission_tokens st
    JOIN ingredients i ON i.id = st.matched_ingredient_id
    WHERE st.submission_id = p_id
      AND st.resolution = 'matched'
      AND st.canonical_name IS NULL
      AND st.resolution_source IN ('deterministic', 'llm', 'human')
  LOOP
    IF inci_normalize(t.raw_token) <> t.ingredient_norm THEN
      INSERT INTO ingredient_aliases (ingredient_id, alias, alias_type, language, source)
      VALUES (
        t.matched_ingredient_id,
        t.raw_token,
        CASE WHEN t.match_type IN ('canonical_fuzzy', 'alias_fuzzy')
             THEN 'typo' ELSE 'synonym' END::alias_type,
        'en',
        'user_submission'
      )
      ON CONFLICT (ingredient_id, alias, language) DO NOTHING;
    END IF;
  END LOOP;

  v_product_slug := regexp_replace(
    regexp_replace(
      lower(trim(s.brand_name) || '-' || trim(s.product_name)
            || '-' || left(v_product_id::text, 8)),
      '[^a-z0-9]+', '-', 'g'),
    '(^-|-$)', '', 'g');

  INSERT INTO products (id, name, slug, brand_id)
  VALUES (v_product_id, trim(s.product_name), v_product_slug, v_brand_id);

  FOR t IN
    SELECT * FROM submission_tokens
    WHERE submission_id = p_id AND resolution <> 'junk'
    ORDER BY position
  LOOP
    v_position := v_position + 1;
    INSERT INTO product_ingredients (product_id, position, ingredient_id)
    VALUES (v_product_id, v_position, t.matched_ingredient_id);
  END LOOP;

  UPDATE product_submissions
  SET status = 'approved',
      product_id = v_product_id,
      verification = verification - 'online_tokens',
      reviewed_by = auth.uid(),
      reviewed_at = now(),
      processed_at = now(),
      locked_at = NULL
  WHERE id = p_id;

  UPDATE submission_tokens
  SET evidence = '[]'::jsonb
  WHERE submission_id = p_id;

  INSERT INTO submission_audit (submission_id, action, actor, payload)
  VALUES (p_id, 'approve', v_actor,
          jsonb_build_object('product_id', v_product_id, 'brand_id', v_brand_id));

  RETURN 'approved';
END;
$$;


REVOKE ALL ON FUNCTION curator_reason(TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION curator_reason(TEXT) TO service_role;

REVOKE ALL ON FUNCTION ingredient_function_catalog() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION ingredient_function_catalog() TO anon, authenticated, service_role;

REVOKE ALL ON FUNCTION ingredient_functions_are_valid(TEXT[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION ingredient_functions_are_valid(TEXT[]) TO anon, authenticated, service_role;

REVOKE ALL ON FUNCTION guard_function_assignments() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION guard_function_assignments() TO service_role;

REVOKE ALL ON FUNCTION guard_merged_ingredient() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION guard_merged_ingredient() TO service_role;

REVOKE ALL ON FUNCTION curator_ingredient_snapshot(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION curator_ingredient_snapshot(UUID) TO service_role;

REVOKE ALL ON FUNCTION preview_ingredient_merge(UUID, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION preview_ingredient_merge(UUID, UUID) TO service_role;

REVOKE ALL ON FUNCTION merge_ingredients(UUID, UUID, TEXT, TEXT, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION merge_ingredients(UUID, UUID, TEXT, TEXT, JSONB) TO service_role;

REVOKE ALL ON FUNCTION preview_ingredient_function(TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION preview_ingredient_function(TEXT, TEXT, TEXT) TO service_role;

REVOKE ALL ON FUNCTION change_ingredient_function(TEXT, TEXT, TEXT, TEXT, TEXT, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION change_ingredient_function(TEXT, TEXT, TEXT, TEXT, TEXT, JSONB) TO service_role;

REVOKE ALL ON FUNCTION rename_ingredient_function(TEXT, TEXT, TEXT, TEXT, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION rename_ingredient_function(TEXT, TEXT, TEXT, TEXT, JSONB) TO service_role;

REVOKE ALL ON FUNCTION merge_ingredient_function(TEXT, TEXT, TEXT, TEXT, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION merge_ingredient_function(TEXT, TEXT, TEXT, TEXT, JSONB) TO service_role;

REVOKE ALL ON FUNCTION retire_ingredient_function(TEXT, TEXT, TEXT, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION retire_ingredient_function(TEXT, TEXT, TEXT, JSONB) TO service_role;

REVOKE ALL ON FUNCTION restore_ingredient_function(TEXT, TEXT, TEXT, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION restore_ingredient_function(TEXT, TEXT, TEXT, JSONB) TO service_role;

REVOKE ALL ON FUNCTION guard_active_brand() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION guard_active_brand() TO service_role;

REVOKE ALL ON FUNCTION update_brand(UUID, TEXT, TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION update_brand(UUID, TEXT, TEXT, TEXT, TEXT) TO service_role;

REVOKE ALL ON FUNCTION curator_brand_snapshot(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION curator_brand_snapshot(UUID) TO service_role;

REVOKE ALL ON FUNCTION preview_brand_merge(UUID, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION preview_brand_merge(UUID, UUID) TO service_role;

REVOKE ALL ON FUNCTION merge_brands(UUID, UUID, TEXT, TEXT, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION merge_brands(UUID, UUID, TEXT, TEXT, JSONB) TO service_role;

REVOKE ALL ON FUNCTION curator_function_catalog() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION curator_function_catalog() TO service_role;

REVOKE ALL ON FUNCTION curator_fill_content(JSONB, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION curator_fill_content(JSONB, JSONB) TO service_role;

REVOKE ALL ON FUNCTION inherit_merged_ingredient_content() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION inherit_merged_ingredient_content() TO service_role;

NOTIFY pgrst, 'reload schema';

REVOKE ALL ON FUNCTION curator_brand_survivor(TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION curator_brand_survivor(TEXT) TO service_role;

REVOKE ALL ON FUNCTION find_product_by_identity(TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION find_product_by_identity(TEXT, TEXT) TO service_role;

REVOKE ALL ON FUNCTION guard_ingredient_reference() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION guard_ingredient_reference() TO service_role;

REVOKE ALL ON FUNCTION apply_product_submission(UUID, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION apply_product_submission(UUID, TEXT) TO service_role;

NOTIFY pgrst, 'reload schema';
