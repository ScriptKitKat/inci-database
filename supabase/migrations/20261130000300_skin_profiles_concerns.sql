DO $$
BEGIN
  IF to_regclass('public.skin_profiles') IS NOT NULL THEN
    ALTER TABLE public.skin_profiles
      ADD COLUMN IF NOT EXISTS concerns text[] NOT NULL DEFAULT '{}';

    NOTIFY pgrst, 'reload schema';
  END IF;
END;
$$;
