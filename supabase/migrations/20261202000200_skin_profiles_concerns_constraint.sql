DO $$
BEGIN
  IF to_regclass('public.skin_profiles') IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = to_regclass('public.skin_profiles')
      AND conname = 'skin_profiles_concerns_valid'
  ) THEN
    ALTER TABLE public.skin_profiles
      ADD CONSTRAINT skin_profiles_concerns_valid CHECK (
        concerns <@ ARRAY['acne', 'wrinkles', 'dark_spots', 'redness',
                         'dryness', 'oiliness', 'sensitive_skin', 'other']::text[]
      );
  END IF;
END;
$$;

NOTIFY pgrst, 'reload schema';
