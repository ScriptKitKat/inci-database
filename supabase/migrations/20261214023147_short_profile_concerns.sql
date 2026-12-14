UPDATE public.skin_profiles
SET concerns = (array_remove(array_remove(concerns, 'sensitive_skin'), 'other'))[1:3]
WHERE concerns && ARRAY['sensitive_skin', 'other']::text[]
   OR cardinality(concerns) > 3;

ALTER TABLE public.skin_profiles
  DROP CONSTRAINT IF EXISTS skin_profiles_concerns_valid;

ALTER TABLE public.skin_profiles
  ADD CONSTRAINT skin_profiles_concerns_valid CHECK (
    concerns <@ ARRAY['acne', 'clogged_pores', 'dark_spots', 'redness',
                     'dryness', 'oiliness', 'wrinkles', 'dullness']::text[]
    AND cardinality(concerns) <= 3
  );

NOTIFY pgrst, 'reload schema';
