BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT plan(11);

SELECT has_table('public', 'skin_profiles', 'skin profiles exists after migration replay');
SELECT is((SELECT relrowsecurity FROM pg_class WHERE oid = 'public.skin_profiles'::regclass),
  true, 'skin profiles has row level security enabled');
SELECT is((SELECT count(*) FROM pg_constraint
  WHERE conrelid = 'public.skin_profiles'::regclass AND conname = 'skin_profiles_concerns_valid'),
  1::BIGINT, 'skin concerns constraint exists once');

INSERT INTO auth.users (id, email) VALUES
  ('60000000-0000-0000-0000-000000000001', 'skin-profile@example.com');
INSERT INTO public.skin_profiles (user_id, first_name, skin_type, sensitivity, age_bracket)
VALUES ('60000000-0000-0000-0000-000000000001', 'Profile', 'dry', 'not_sensitive', 'age_25_34');

SELECT lives_ok($$ UPDATE public.skin_profiles SET concerns = ARRAY['acne', 'clogged_pores', 'dark_spots'] $$,
  'acne, clogged pores and dark spots are accepted');
SELECT lives_ok($$ UPDATE public.skin_profiles SET concerns = ARRAY['redness', 'dryness', 'oiliness'] $$,
  'redness, dryness and oiliness are accepted');
SELECT lives_ok($$ UPDATE public.skin_profiles SET concerns = ARRAY['wrinkles', 'dullness'] $$,
  'wrinkles and dullness are accepted');
SELECT throws_ok($$ UPDATE public.skin_profiles SET concerns = ARRAY['acne', 'sensitive_skin'] $$,
  '23514', 'new row for relation "skin_profiles" violates check constraint "skin_profiles_concerns_valid"',
  'sensitive skin concern is rejected');
SELECT throws_ok($$ UPDATE public.skin_profiles SET concerns = ARRAY['acne', 'other'] $$,
  '23514', 'new row for relation "skin_profiles" violates check constraint "skin_profiles_concerns_valid"',
  'other concern is rejected');
SELECT throws_ok($$ UPDATE public.skin_profiles SET concerns = ARRAY['acne', 'invalid'] $$,
  '23514', 'new row for relation "skin_profiles" violates check constraint "skin_profiles_concerns_valid"',
  'unsupported concerns are rejected');
SELECT throws_ok($$ UPDATE public.skin_profiles SET concerns = ARRAY['acne', 'redness', 'dryness', 'wrinkles'] $$,
  '23514', 'new row for relation "skin_profiles" violates check constraint "skin_profiles_concerns_valid"',
  'more than three concerns are rejected');
SELECT lives_ok($$ UPDATE public.skin_profiles SET concerns = '{}' $$,
  'empty concerns are accepted');

SELECT * FROM finish();
ROLLBACK;
