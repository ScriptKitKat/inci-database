CREATE OR REPLACE FUNCTION approve_submission(p_id uuid, p_tokens jsonb, p_brand_id uuid DEFAULT NULL, p_product_id uuid DEFAULT NULL,
  p_reason text DEFAULT NULL, p_brand_name text DEFAULT NULL, p_product_name text DEFAULT NULL, p_barcode text DEFAULT NULL) RETURNS uuid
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
  IF p_product_name IS NOT NULL OR p_barcode IS NOT NULL THEN
    PERFORM update_product(v_product, v_brand, coalesce(p_product_name, (SELECT name FROM products WHERE id = v_product)),
      coalesce(p_barcode, (SELECT barcode FROM products WHERE id = v_product)));
  END IF;
  SELECT coalesce(max(version), 0) + 1 INTO v_version FROM product_formulas WHERE product_id = v_product;
  UPDATE product_formulas SET is_current = false WHERE product_id = v_product AND is_current;
  INSERT INTO product_formulas(product_id, version, is_current, submission_id, approved_by, approved_at)
    VALUES (v_product, v_version, true, p_id, v_actor, now()) RETURNING id INTO v_formula;
  FOR t IN SELECT value FROM jsonb_array_elements(p_tokens) ORDER BY (value->>'position')::int LOOP
    SELECT * INTO STRICT tok FROM submission_tokens WHERE submission_id = p_id AND position = (t->>'position')::int;
    IF t->>'resolution' IS NULL OR t->>'resolution' NOT IN ('matched','new','junk') THEN RAISE EXCEPTION 'resolve every token'; END IF;
    v_ingredient := NULL;
    IF t->>'resolution' = 'matched' THEN
      v_ingredient := (t->>'ingredient_id')::uuid;
      PERFORM 1 FROM ingredients WHERE id = v_ingredient AND merged_into_id IS NULL FOR UPDATE;
      IF NOT FOUND THEN RAISE EXCEPTION 'choose an active ingredient'; END IF;
    ELSIF t->>'resolution' = 'new' THEN
      v_name := btrim(coalesce(t->>'inci_name', tok.raw_text));
      PERFORM pg_advisory_xact_lock(hashtextextended(lower(v_name), 0));
      IF EXISTS (SELECT 1 FROM ingredients WHERE lower(inci_name) = lower(v_name)) THEN
        RAISE EXCEPTION '%', format('Ingredient "%s" (token #%s) already exists; match it instead of marking New', v_name,
          (SELECT count(*) FROM submission_tokens st WHERE st.submission_id = p_id AND st.position <= tok.position)) USING ERRCODE = '23505';
      END IF;
      BEGIN
        INSERT INTO ingredients(inci_name) VALUES (v_name) RETURNING id INTO v_ingredient;
      EXCEPTION WHEN unique_violation THEN
        RAISE EXCEPTION '%', format('Ingredient "%s" (token #%s) already exists; match it instead of marking New', v_name,
          (SELECT count(*) FROM submission_tokens st WHERE st.submission_id = p_id AND st.position <= tok.position)) USING ERRCODE = '23505';
      END;
    END IF;
    UPDATE submission_tokens SET ingredient_id = v_ingredient, resolution = t->>'resolution'
      WHERE submission_id = p_id AND position = tok.position;
    IF t->>'resolution' <> 'junk' THEN
      INSERT INTO product_ingredients(formula_id, position, raw_text, ingredient_id, is_optional)
        VALUES (v_formula, tok.position, tok.raw_text, v_ingredient, coalesce((t->>'is_optional')::boolean, (tok.evidence->>'is_optional')::boolean, false));
      IF inci_normalize(tok.raw_text) <> (SELECT inci_normalize(inci_name) FROM ingredients WHERE id = v_ingredient)
        AND position('%' in tok.raw_text) = 0 THEN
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
REVOKE ALL ON FUNCTION approve_submission(uuid,jsonb,uuid,uuid,text,text,text,text) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION approve_submission(uuid,jsonb,uuid,uuid,text,text,text,text) TO authenticated;

CREATE OR REPLACE FUNCTION create_ingredient(p_inci_name text, p_cosing_ref_no text DEFAULT NULL, p_cas_no text DEFAULT NULL, p_ec_no text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_id uuid;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended(lower(btrim(p_inci_name)), 0));
  IF EXISTS (SELECT 1 FROM ingredients WHERE lower(inci_name) = lower(btrim(p_inci_name))) THEN RAISE EXCEPTION '%', format('Ingredient "%s" already exists', btrim(p_inci_name)) USING ERRCODE = '23505'; END IF;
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
  UPDATE ingredients SET inci_name = btrim(p_inci_name), cosing_ref_no = nullif(btrim(p_cosing_ref_no), ''), cas_no = nullif(btrim(p_cas_no), ''), ec_no = nullif(btrim(p_ec_no), '') WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_id, 'update', v_before, (SELECT to_jsonb(i) FROM ingredients i WHERE id = p_id), v_actor, NULL);
END;
$$;
REVOKE ALL ON FUNCTION public.update_ingredient(uuid,text,text,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.update_ingredient(uuid,text,text,text,text) TO authenticated;
