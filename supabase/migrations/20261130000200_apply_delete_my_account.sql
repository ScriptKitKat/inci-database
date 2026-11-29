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
    EXECUTE 'DELETE FROM public.product_submissions WHERE submitted_by = $1' USING v_user;
  END IF;

  DELETE FROM auth.users WHERE id = v_user;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_my_account() FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.delete_my_account() TO authenticated;
