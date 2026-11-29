ALTER TABLE public.skin_profiles
  ADD COLUMN IF NOT EXISTS concerns text[] NOT NULL DEFAULT '{}';

NOTIFY pgrst, 'reload schema';
