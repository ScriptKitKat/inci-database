ALTER TABLE public.product_submissions
  DROP CONSTRAINT IF EXISTS product_submissions_submitted_by_fkey;

ALTER TABLE public.product_submissions
  ADD CONSTRAINT product_submissions_submitted_by_fkey
    FOREIGN KEY (submitted_by) REFERENCES auth.users(id) ON DELETE SET NULL;

ALTER TABLE public.product_submissions
  DROP CONSTRAINT IF EXISTS product_submissions_photo_paths_check;

ALTER TABLE public.product_submissions
  ADD CONSTRAINT product_submissions_photo_paths_check
    CHECK (
      (label_photo_path IS NULL AND front_photo_path IS NULL)
      OR (
        label_photo_path IS NOT NULL
        AND front_photo_path IS NOT NULL
        AND (
          submitted_by IS NULL
          OR (
            starts_with(label_photo_path, submitted_by::text || '/')
            AND starts_with(front_photo_path, submitted_by::text || '/')
          )
        )
      )
    );

CREATE OR REPLACE FUNCTION public.delete_my_account()
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_user UUID := auth.uid();
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'not authorized: sign in to delete your account'
      USING ERRCODE = '42501';
  END IF;

  IF to_regclass('public.skin_profiles') IS NOT NULL AND EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'skin_profiles'
      AND column_name = 'user_id'
  ) THEN
    EXECUTE 'DELETE FROM public.skin_profiles WHERE user_id = $1' USING v_user;
  END IF;

  IF to_regclass('public.product_submissions') IS NOT NULL AND EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'product_submissions'
      AND column_name = 'submitted_by'
  ) THEN
    EXECUTE 'UPDATE public.product_submissions SET submitted_by = NULL WHERE submitted_by = $1' USING v_user;
  END IF;

  DELETE FROM auth.users WHERE id = v_user;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_my_account() FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.delete_my_account() TO authenticated;
