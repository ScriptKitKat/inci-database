INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('product-submission-photos', 'product-submission-photos', false, 5242880, '{image/jpeg}')
ON CONFLICT (id) DO UPDATE
SET public = false,
    file_size_limit = 5242880,
    allowed_mime_types = '{image/jpeg}';

DROP POLICY IF EXISTS product_submission_photos_insert_own ON storage.objects;
CREATE POLICY product_submission_photos_insert_own ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'product-submission-photos'
    AND name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/(label|front)\.jpg$'
    AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
  );

ALTER TABLE public.product_submissions
  ADD COLUMN IF NOT EXISTS source TEXT,
  ADD COLUMN IF NOT EXISTS label_photo_path TEXT,
  ADD COLUMN IF NOT EXISTS front_photo_path TEXT;

ALTER TABLE public.product_submissions
  DROP CONSTRAINT IF EXISTS product_submissions_source_check,
  DROP CONSTRAINT IF EXISTS product_submissions_photo_paths_check;

ALTER TABLE public.product_submissions
  ADD CONSTRAINT product_submissions_source_check
    CHECK (source IN ('search', 'scan')),
  ADD CONSTRAINT product_submissions_photo_paths_check
    CHECK (
      (label_photo_path IS NULL AND front_photo_path IS NULL)
      OR (
        label_photo_path IS NOT NULL
        AND front_photo_path IS NOT NULL
        AND starts_with(label_photo_path, submitted_by::text || '/')
        AND starts_with(front_photo_path, submitted_by::text || '/')
      )
    );

DROP FUNCTION IF EXISTS public.submit_product_submission(TEXT, TEXT, TEXT);

CREATE OR REPLACE FUNCTION public.submit_product_submission(
  p_brand_name          TEXT,
  p_product_name        TEXT,
  p_raw_ingredient_text TEXT,
  p_source              TEXT DEFAULT 'search',
  p_label_photo_path    TEXT DEFAULT NULL,
  p_front_photo_path    TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user         UUID := auth.uid();
  v_brand        TEXT := trim(coalesce(p_brand_name, ''));
  v_product      TEXT := trim(coalesce(p_product_name, ''));
  v_label        TEXT := trim(coalesce(p_raw_ingredient_text, ''));
  v_photo_folder TEXT;
  v_id           UUID;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'not authorized: sign in to submit a product'
      USING ERRCODE = '42501';
  END IF;
  IF v_brand = '' OR length(v_brand) > 200 THEN
    RAISE EXCEPTION 'brand name must be 1-200 characters' USING ERRCODE = '22023';
  END IF;
  IF v_product = '' OR length(v_product) > 300 THEN
    RAISE EXCEPTION 'product name must be 1-300 characters' USING ERRCODE = '22023';
  END IF;
  IF v_label = '' OR length(v_label) > 20000 THEN
    RAISE EXCEPTION 'ingredient list must be 1-20000 characters' USING ERRCODE = '22023';
  END IF;
  IF p_source IS NULL OR p_source NOT IN ('search', 'scan') THEN
    RAISE EXCEPTION 'source must be search or scan' USING ERRCODE = '22023';
  END IF;

  IF p_source = 'search' THEN
    IF p_label_photo_path IS NOT NULL OR p_front_photo_path IS NOT NULL THEN
      RAISE EXCEPTION 'search submissions cannot include photos' USING ERRCODE = '22023';
    END IF;
  ELSE
    IF p_label_photo_path IS NULL OR p_front_photo_path IS NULL THEN
      RAISE EXCEPTION 'scan submissions require a label photo and a front photo'
        USING ERRCODE = '22023';
    END IF;
    v_photo_folder := substring(
      p_label_photo_path
      FROM '^([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})/label\.jpg$'
    );
    IF v_photo_folder IS NULL
      OR split_part(v_photo_folder, '/', 1) <> v_user::TEXT
      OR p_front_photo_path <> v_photo_folder || '/front.jpg'
    THEN
      RAISE EXCEPTION 'photo paths must be <your user id>/<request id>/label.jpg and front.jpg in the same request folder'
        USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM storage.objects o
      WHERE o.bucket_id = 'product-submission-photos'
        AND o.name = p_label_photo_path
        AND o.owner_id = v_user::TEXT
    ) THEN
      RAISE EXCEPTION 'label photo has not been uploaded' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM storage.objects o
      WHERE o.bucket_id = 'product-submission-photos'
        AND o.name = p_front_photo_path
        AND o.owner_id = v_user::TEXT
    ) THEN
      RAISE EXCEPTION 'front photo has not been uploaded' USING ERRCODE = '22023';
    END IF;
  END IF;

  FOR v_attempt IN 1..2 LOOP
    INSERT INTO product_submissions
      (submitted_by, brand_name, product_name, raw_ingredient_text,
       source, label_photo_path, front_photo_path)
    VALUES (v_user, v_brand, v_product, v_label,
            p_source, p_label_photo_path, p_front_photo_path)
    ON CONFLICT (submitted_by, submission_fingerprint)
      WHERE submitted_by IS NOT NULL
        AND status IN (
          'received', 'triaging', 'verifying', 'batch_preparing',
          'decision_ready', 'pending_human'
        )
    DO NOTHING
    RETURNING id INTO v_id;

    IF v_id IS NOT NULL THEN
      INSERT INTO submission_audit (submission_id, action, actor, payload)
      VALUES (v_id, 'submitted', v_user::TEXT, jsonb_build_object('source', p_source));
      RETURN v_id;
    END IF;

    SELECT id INTO v_id
    FROM product_submissions
    WHERE submitted_by = v_user
      AND submission_fingerprint = public.product_submission_fingerprint(
        v_brand, v_product, v_label
      )
      AND status IN (
        'received', 'triaging', 'verifying', 'batch_preparing',
        'decision_ready', 'pending_human'
      )
    ORDER BY created_at, id
    LIMIT 1;

    IF v_id IS NOT NULL THEN
      IF p_source = 'scan' THEN
        UPDATE product_submissions
        SET source = 'scan',
            label_photo_path = p_label_photo_path,
            front_photo_path = p_front_photo_path
        WHERE id = v_id
          AND label_photo_path IS NULL
          AND front_photo_path IS NULL;
        IF FOUND THEN
          INSERT INTO submission_audit (submission_id, action, actor, payload)
          VALUES (v_id, 'photos_attached', v_user::TEXT, jsonb_build_object(
            'source', 'scan',
            'label_photo_path', p_label_photo_path,
            'front_photo_path', p_front_photo_path
          ));
        END IF;
      END IF;
      RETURN v_id;
    END IF;
  END LOOP;

  RAISE EXCEPTION 'failed to submit product'
    USING ERRCODE = '40001';
END;
$$;

REVOKE ALL ON FUNCTION public.submit_product_submission(TEXT, TEXT, TEXT, TEXT, TEXT, TEXT)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_product_submission(TEXT, TEXT, TEXT, TEXT, TEXT, TEXT)
  TO authenticated;
