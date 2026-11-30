ALTER TABLE products
  ADD COLUMN IF NOT EXISTS published BOOLEAN NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS unpublished_reason TEXT,
  ADD COLUMN IF NOT EXISTS unpublished_at TIMESTAMPTZ;

DROP POLICY IF EXISTS public_read_products ON products;
CREATE POLICY public_read_products ON products FOR SELECT USING (published);
DROP POLICY IF EXISTS public_read_product_ingredients ON product_ingredients;
CREATE POLICY public_read_product_ingredients ON product_ingredients FOR SELECT
  USING (EXISTS (SELECT 1 FROM products WHERE id = product_id AND published));

CREATE OR REPLACE FUNCTION unpublish_product(p_product_id UUID, p_reason TEXT, p_actor TEXT DEFAULT NULL)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_published BOOLEAN;
  v_submission_id UUID;
BEGIN
  PERFORM assert_curator_or_service();
  IF length(trim(coalesce(p_reason, ''))) < 10 THEN
    RAISE EXCEPTION 'pull-back reason must be at least 10 characters';
  END IF;
  SELECT published INTO v_published FROM products WHERE id = p_product_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'product % not found', p_product_id; END IF;
  IF NOT v_published THEN RETURN; END IF;
  UPDATE products SET published = false, unpublished_reason = trim(p_reason),
    unpublished_at = now(), updated_at = now() WHERE id = p_product_id;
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
