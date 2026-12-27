CREATE OR REPLACE FUNCTION submit_submission(p_brand_name text, p_product_name text, p_raw_ingredient_text text,
  p_product_id uuid DEFAULT NULL, p_photos jsonb DEFAULT '[]', p_fingerprint text DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_id uuid; p jsonb; v_fingerprint text;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'sign in to submit' USING ERRCODE = '42501'; END IF;
  IF p_photos IS NULL OR jsonb_typeof(p_photos) <> 'array' OR jsonb_array_length(p_photos) NOT IN (0,1,2) THEN
    RAISE EXCEPTION 'provide no photos, a front photo, or front and label photos together' USING ERRCODE = '22023';
  END IF;
  IF jsonb_array_length(p_photos) = 1 AND p_photos->0->>'sort_order' IS DISTINCT FROM '0' THEN
    RAISE EXCEPTION 'a single photo must be the front photo' USING ERRCODE = '22023';
  END IF;
  v_fingerprint := encode(extensions.digest(jsonb_build_array(inci_normalize(p_brand_name),
    inci_normalize(p_product_name), lower(btrim(regexp_replace(p_raw_ingredient_text, '[[:space:]]+', ' ', 'g'))), p_product_id)::text, 'sha256'), 'hex');
  IF p_fingerprint IS NOT NULL AND p_fingerprint <> v_fingerprint THEN
    RAISE EXCEPTION 'fingerprint does not match submission' USING ERRCODE = '22023';
  END IF;
  INSERT INTO submissions(submitted_by, brand_name, product_name, raw_ingredient_text, product_id, fingerprint)
  VALUES (auth.uid(), btrim(p_brand_name), btrim(p_product_name), p_raw_ingredient_text, p_product_id, v_fingerprint)
  RETURNING id INTO v_id;
  FOR p IN SELECT value FROM jsonb_array_elements(p_photos) LOOP
    IF NOT EXISTS (SELECT 1 FROM storage.objects o WHERE o.bucket_id = 'product-submission-photos'
      AND o.name = p->>'storage_path' AND o.owner_id = auth.uid()::text
      AND starts_with(o.name, auth.uid()::text || '/')) THEN
      RAISE EXCEPTION 'photo must be uploaded by caller' USING ERRCODE = '22023';
    END IF;
    IF (p->>'sort_order')::int NOT IN (0,1) THEN RAISE EXCEPTION 'photo order must be front 0 or label 1'; END IF;
    INSERT INTO submission_photos VALUES (v_id, p->>'storage_path', (p->>'sort_order')::int);
  END LOOP;
  INSERT INTO submission_jobs(submission_id) VALUES (v_id);
  INSERT INTO audit_log(entity_type, entity_id, action, actor) VALUES ('submission', v_id, 'submit', auth.uid());
  RETURN v_id;
END;
$$;
