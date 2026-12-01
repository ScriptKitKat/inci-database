CREATE TABLE IF NOT EXISTS curator_audit (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  entity_type TEXT NOT NULL,
  entity_id UUID NOT NULL,
  action TEXT NOT NULL,
  actor TEXT NOT NULL,
  before JSONB NOT NULL DEFAULT '{}'::jsonb,
  after JSONB NOT NULL DEFAULT '{}'::jsonb,
  reason TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS curator_audit_entity_history_idx ON curator_audit(entity_type, entity_id, created_at);
ALTER TABLE curator_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON curator_audit FROM PUBLIC, anon, authenticated;
GRANT ALL ON curator_audit TO service_role;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM products GROUP BY brand_id, lower(name) HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'duplicate products found for (brand_id, lower(name)); resolve duplicates before creating the unique index';
  END IF;
END;
$$;
CREATE UNIQUE INDEX IF NOT EXISTS products_brand_id_lower_name_key ON products(brand_id, lower(name));

CREATE OR REPLACE FUNCTION unpublish_product(p_product_id UUID, p_reason TEXT, p_actor TEXT DEFAULT NULL)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_before JSONB;
  v_after JSONB;
  v_published BOOLEAN;
  v_submission_id UUID;
BEGIN
  PERFORM assert_curator_or_service();
  IF length(trim(coalesce(p_reason, ''))) < 10 THEN
    RAISE EXCEPTION 'pull-back reason must be at least 10 characters';
  END IF;
  SELECT published, jsonb_build_object('published', published, 'unpublished_reason', unpublished_reason, 'unpublished_at', unpublished_at)
    INTO v_published, v_before FROM products WHERE id = p_product_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'product % not found', p_product_id; END IF;
  IF NOT v_published THEN RETURN; END IF;
  UPDATE products SET published = false, unpublished_reason = trim(p_reason),
    unpublished_at = now(), updated_at = now() WHERE id = p_product_id;
  SELECT jsonb_build_object('published', published, 'unpublished_reason', unpublished_reason, 'unpublished_at', unpublished_at)
    INTO v_after FROM products WHERE id = p_product_id;
  INSERT INTO curator_audit(entity_type, entity_id, action, actor, before, after, reason)
    VALUES ('product', p_product_id, 'unpublish', coalesce(p_actor, auth.uid()::text, 'service'), v_before, v_after, trim(p_reason));
  SELECT id INTO v_submission_id FROM product_submissions
    WHERE product_id = p_product_id AND status = 'approved'
    ORDER BY processed_at DESC NULLS LAST, id DESC LIMIT 1;
  IF v_submission_id IS NOT NULL THEN
    INSERT INTO submission_audit (submission_id, action, actor, payload)
    VALUES (v_submission_id, 'unpublish', coalesce(p_actor, auth.uid()::text, 'service'),
      jsonb_build_object('product_id', p_product_id, 'reason', trim(p_reason)));
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION revise_product_ingredients(p_product_id UUID, p_ingredient_ids UUID[], p_actor TEXT DEFAULT NULL)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_previous UUID[];
  v_submission_id UUID;
BEGIN
  PERFORM assert_curator_or_service();
  LOCK TABLE product_ingredients IN SHARE ROW EXCLUSIVE MODE;
  PERFORM 1 FROM products WHERE id = p_product_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'product % not found', p_product_id; END IF;
  IF coalesce(cardinality(p_ingredient_ids), 0) = 0 THEN
    RAISE EXCEPTION 'product must keep at least one ingredient';
  END IF;
  IF array_position(p_ingredient_ids, NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'ingredient list must not contain nulls';
  END IF;
  IF EXISTS (SELECT 1 FROM unnest(p_ingredient_ids) AS ids(id)
    WHERE NOT EXISTS (SELECT 1 FROM ingredients i WHERE i.id = ids.id)) THEN
    RAISE EXCEPTION 'ingredient list contains unknown ids';
  END IF;
  IF EXISTS (SELECT 1 FROM product_ingredients WHERE product_id <> p_product_id
    GROUP BY product_id HAVING array_agg(ingredient_id ORDER BY position) =
      ARRAY(SELECT unnest(p_ingredient_ids))) THEN
    RAISE EXCEPTION 'another product already has this ordered formula';
  END IF;
  SELECT array_agg(ingredient_id ORDER BY position) INTO v_previous
    FROM product_ingredients WHERE product_id = p_product_id;
  DELETE FROM product_ingredients WHERE product_id = p_product_id;
  INSERT INTO product_ingredients (product_id, ingredient_id, position)
    SELECT p_product_id, id, position::INTEGER
    FROM unnest(p_ingredient_ids) WITH ORDINALITY AS entries(id, position);
  UPDATE products SET updated_at = now() WHERE id = p_product_id;
  IF v_previous IS DISTINCT FROM ARRAY(SELECT unnest(p_ingredient_ids)) THEN
    INSERT INTO curator_audit(entity_type, entity_id, action, actor, before, after)
      VALUES ('product', p_product_id, 'revise_ingredients', coalesce(p_actor, auth.uid()::text, 'service'),
        jsonb_build_object('ingredient_ids', coalesce(v_previous, '{}'::UUID[])),
        jsonb_build_object('ingredient_ids', ARRAY(SELECT unnest(p_ingredient_ids))));
  END IF;
  SELECT id INTO v_submission_id FROM product_submissions
    WHERE product_id = p_product_id AND status = 'approved'
    ORDER BY processed_at DESC NULLS LAST, id DESC LIMIT 1;
  IF v_submission_id IS NOT NULL THEN
    INSERT INTO submission_audit (submission_id, action, actor, payload)
    VALUES (v_submission_id, 'revise_ingredients', coalesce(p_actor, auth.uid()::text, 'service'),
      jsonb_build_object('product_id', p_product_id, 'previous_ingredient_ids', coalesce(v_previous, '{}'::UUID[]),
        'new_ingredient_ids', ARRAY(SELECT unnest(p_ingredient_ids))));
  END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION unpublish_product(UUID, TEXT, TEXT) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION revise_product_ingredients(UUID, UUID[], TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION unpublish_product(UUID, TEXT, TEXT) TO service_role, authenticated;
GRANT EXECUTE ON FUNCTION revise_product_ingredients(UUID, UUID[], TEXT) TO service_role, authenticated;

CREATE OR REPLACE FUNCTION republish_product(p_product_id UUID, p_reason TEXT, p_actor TEXT DEFAULT NULL)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_product products%ROWTYPE;
BEGIN
  PERFORM assert_curator_or_service();
  IF length(trim(coalesce(p_reason, ''))) < 10 THEN
    RAISE EXCEPTION 'republish reason must be at least 10 characters';
  END IF;
  SELECT * INTO v_product FROM products WHERE id = p_product_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'product % not found', p_product_id; END IF;
  IF v_product.published THEN RETURN; END IF;
  UPDATE products SET published = true, unpublished_reason = NULL, unpublished_at = NULL, updated_at = now()
    WHERE id = p_product_id;
  INSERT INTO curator_audit(entity_type, entity_id, action, actor, before, after, reason)
    VALUES ('product', p_product_id, 'republish', coalesce(p_actor, auth.uid()::text, 'service'),
      jsonb_build_object('published', v_product.published, 'unpublished_reason', v_product.unpublished_reason, 'unpublished_at', v_product.unpublished_at),
      jsonb_build_object('published', true, 'unpublished_reason', NULL, 'unpublished_at', NULL), trim(p_reason));
END;
$$;

CREATE OR REPLACE FUNCTION update_product_details(p_product_id UUID, p_name TEXT, p_brand_id UUID, p_short_description TEXT, p_actor TEXT DEFAULT NULL)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_product products%ROWTYPE;
  v_name TEXT := trim(coalesce(p_name, ''));
  v_description TEXT := nullif(trim(p_short_description), '');
  v_brand_name TEXT;
  v_slug TEXT;
  v_base TEXT;
  v_suffix_length INTEGER := 0;
  v_attempt INTEGER := 0;
  v_constraint TEXT;
BEGIN
  PERFORM assert_curator_or_service();
  SELECT * INTO v_product FROM products WHERE id = p_product_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'product % not found', p_product_id; END IF;
  IF v_name = '' THEN RAISE EXCEPTION 'product name must not be blank'; END IF;
  SELECT name INTO v_brand_name FROM brands WHERE id = p_brand_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'brand % not found', p_brand_id; END IF;
  IF EXISTS (SELECT 1 FROM products WHERE brand_id = p_brand_id AND lower(name) = lower(v_name) AND id <> p_product_id) THEN
    RAISE EXCEPTION 'another product already has this brand and name';
  END IF;
  IF v_product.name = v_name AND v_product.brand_id = p_brand_id AND v_product.short_description IS NOT DISTINCT FROM v_description THEN RETURN; END IF;
  v_slug := v_product.slug;
  IF v_product.name <> v_name OR v_product.brand_id <> p_brand_id THEN
    v_base := trim(both '-' FROM regexp_replace(lower(v_brand_name || '-' || v_name), '[^a-z0-9]+', '-', 'g'));
    v_slug := coalesce(nullif(v_base, ''), 'product');
    v_base := v_slug;
  END IF;
  LOOP
    BEGIN
      UPDATE products SET name = v_name, brand_id = p_brand_id, short_description = v_description, slug = v_slug, updated_at = now()
        WHERE id = p_product_id;
      EXIT;
    EXCEPTION WHEN unique_violation THEN
      GET STACKED DIAGNOSTICS v_constraint = CONSTRAINT_NAME;
      IF v_constraint = 'products_brand_id_lower_name_key' THEN
        RAISE EXCEPTION 'another product already has this brand and name';
      END IF;
      IF v_constraint NOT IN ('idx_products_slug', 'products_slug_key') OR v_base IS NULL THEN RAISE; END IF;
      v_suffix_length := CASE WHEN v_suffix_length = 0 THEN 8 ELSE least(v_suffix_length + 4, 36) END;
      IF v_suffix_length = 36 THEN v_attempt := v_attempt + 1; END IF;
      v_slug := v_base || '-' || left(p_product_id::text, v_suffix_length)
        || CASE WHEN v_attempt > 1 THEN '-' || v_attempt::text ELSE '' END;
    END;
  END LOOP;
  INSERT INTO curator_audit(entity_type, entity_id, action, actor, before, after)
    VALUES ('product', p_product_id, 'update_details', coalesce(p_actor, auth.uid()::text, 'service'),
      jsonb_build_object('name', v_product.name, 'brand_id', v_product.brand_id, 'slug', v_product.slug, 'short_description', v_product.short_description),
      jsonb_build_object('name', v_name, 'brand_id', p_brand_id, 'slug', v_slug, 'short_description', v_description));
END;
$$;

REVOKE EXECUTE ON FUNCTION republish_product(UUID, TEXT, TEXT) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION update_product_details(UUID, TEXT, UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION republish_product(UUID, TEXT, TEXT) TO service_role, authenticated;
GRANT EXECUTE ON FUNCTION update_product_details(UUID, TEXT, UUID, TEXT, TEXT) TO service_role, authenticated;

NOTIFY pgrst, 'reload schema';
