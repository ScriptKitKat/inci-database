UPDATE public.skin_profiles
SET age_bracket = 'age_45_54'
WHERE age_bracket = 'age_45_plus';

ALTER TABLE public.skin_profiles
  DROP CONSTRAINT IF EXISTS skin_profiles_age_bracket_valid;

ALTER TABLE public.skin_profiles
  ADD CONSTRAINT skin_profiles_age_bracket_valid CHECK (
    age_bracket IN ('under_18', 'age_18_24', 'age_25_34', 'age_35_44',
                    'age_45_54', 'age_55_64', 'age_65_74', 'age_75_plus')
  );

NOTIFY pgrst, 'reload schema';
