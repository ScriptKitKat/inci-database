BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT plan(36);

SELECT ok(has_function_privilege('authenticated', 'public.delete_my_account()', 'EXECUTE'),
  'authenticated can execute');
SELECT ok(NOT has_function_privilege('anon', 'public.delete_my_account()', 'EXECUTE'),
  'anon cannot execute');
SELECT ok(NOT has_function_privilege('service_role', 'public.delete_my_account()', 'EXECUTE'),
  'service_role has no execute grant');
SELECT is((SELECT prosecdef FROM pg_proc WHERE oid = 'public.delete_my_account()'::regprocedure),
  true, 'account deletion runs as the definer');
SELECT is((SELECT proconfig FROM pg_proc WHERE oid = 'public.delete_my_account()'::regprocedure),
  ARRAY['search_path=public, auth, pg_temp'], 'search path is fixed');

SET LOCAL ROLE anon;
SELECT throws_ok($$ SELECT public.delete_my_account() $$,
  '42501', NULL, 'anonymous callers cannot delete accounts');
RESET ROLE;
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"role":"authenticated"}';
SELECT throws_ok($$ SELECT public.delete_my_account() $$,
  '42501', 'not authorized: sign in to delete your account', 'missing user id is rejected');
RESET ROLE;

INSERT INTO auth.users (id, email) VALUES
  ('20000000-0000-0000-0000-000000000001', 'delete-without-profile@example.com'),
  ('20000000-0000-0000-0000-000000000002', 'delete-with-profile@example.com'),
  ('20000000-0000-0000-0000-000000000003', 'retained-account@example.com'),
  ('20000000-0000-0000-0000-000000000004', 'delete-profile-drift@example.com'),
  ('20000000-0000-0000-0000-000000000005', 'delete-submissions-drift@example.com'),
  ('20000000-0000-0000-0000-000000000006', 'delete-submissions-absent@example.com'),
  ('20000000-0000-0000-0000-000000000007', 'delete-with-scan-photos@example.com');

INSERT INTO storage.objects (bucket_id, name, owner_id) VALUES
  ('product-submission-photos', '20000000-0000-0000-0000-000000000007/50000000-0000-0000-0000-000000000001/label.jpg', '20000000-0000-0000-0000-000000000007'),
  ('product-submission-photos', '20000000-0000-0000-0000-000000000007/50000000-0000-0000-0000-000000000001/front.jpg', '20000000-0000-0000-0000-000000000007');

CREATE TEMP TABLE catalog_before AS
SELECT (SELECT count(*) FROM public.products) AS products,
       (SELECT count(*) FROM public.brands) AS brands,
       (SELECT count(*) FROM public.ingredients) AS ingredients;

ALTER TABLE public.skin_profiles RENAME TO saved_skin_profiles;

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"20000000-0000-0000-0000-000000000001","role":"authenticated"}';
SELECT lives_ok($$ SELECT public.delete_my_account() $$, 'deletion works without skin_profiles');
RESET ROLE;
SELECT is_empty($$ SELECT id FROM auth.users WHERE id = '20000000-0000-0000-0000-000000000001' $$,
  'account without a profile is deleted');

CREATE TABLE public.skin_profiles (first_name TEXT);
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"20000000-0000-0000-0000-000000000004","role":"authenticated"}';
SELECT lives_ok($$ SELECT public.delete_my_account() $$, 'profile table without user_id is skipped');
RESET ROLE;
SELECT is_empty($$ SELECT id FROM auth.users WHERE id = '20000000-0000-0000-0000-000000000004' $$,
  'account is deleted despite profile column drift');
ALTER TABLE public.skin_profiles RENAME TO drifted_skin_profiles;
ALTER TABLE public.saved_skin_profiles RENAME TO skin_profiles;

INSERT INTO public.skin_profiles (user_id, first_name, skin_type, sensitivity, age_bracket) VALUES
  ('20000000-0000-0000-0000-000000000002', 'Delete', 'dry', 'not_sensitive', 'age_25_34'),
  ('20000000-0000-0000-0000-000000000003', 'Keep', 'normal', 'not_sensitive', 'age_25_34');

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"20000000-0000-0000-0000-000000000002","role":"authenticated"}';
SELECT public.submit_product_submission('Acme', 'Delete serum', 'Water');
SET LOCAL request.jwt.claims = '{"sub":"20000000-0000-0000-0000-000000000003","role":"authenticated"}';
SELECT public.submit_product_submission('Acme', 'Keep serum', 'Water');
SET LOCAL request.jwt.claims = '{"sub":"20000000-0000-0000-0000-000000000007","role":"authenticated"}';
SELECT public.submit_product_submission('Acme', 'Scan toner', 'Glycerin', 'scan',
  '20000000-0000-0000-0000-000000000007/50000000-0000-0000-0000-000000000001/label.jpg',
  '20000000-0000-0000-0000-000000000007/50000000-0000-0000-0000-000000000001/front.jpg');
RESET ROLE;

INSERT INTO public.submission_tokens (submission_id, position, raw_token, normalized_token)
SELECT id, 1, 'Water', 'water' FROM public.product_submissions
WHERE submitted_by IN ('20000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000003');
INSERT INTO public.submission_tokens (submission_id, position, raw_token, normalized_token)
SELECT id, 1, 'Glycerin', 'glycerin' FROM public.product_submissions
WHERE submitted_by = '20000000-0000-0000-0000-000000000007';

CREATE TEMP TABLE account_submissions AS
SELECT id, submitted_by, label_photo_path, front_photo_path FROM public.product_submissions
WHERE submitted_by IN (
  '20000000-0000-0000-0000-000000000002',
  '20000000-0000-0000-0000-000000000003',
  '20000000-0000-0000-0000-000000000007'
);

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"20000000-0000-0000-0000-000000000002","role":"authenticated"}';
SELECT lives_ok($$ SELECT public.delete_my_account() $$, 'signed-in user deletes an account with submissions and profile');
RESET ROLE;

SELECT is_empty($$ SELECT id FROM auth.users WHERE id = '20000000-0000-0000-0000-000000000002' $$,
  'caller auth row is deleted');
SELECT is_empty($$ SELECT user_id FROM public.skin_profiles WHERE user_id = '20000000-0000-0000-0000-000000000002' $$,
  'caller profile is deleted');
SELECT results_eq(
  $$ SELECT id FROM public.product_submissions WHERE id IN
     (SELECT id FROM account_submissions WHERE submitted_by = '20000000-0000-0000-0000-000000000002') $$,
  $$ SELECT id FROM account_submissions WHERE submitted_by = '20000000-0000-0000-0000-000000000002' $$,
  'caller submissions are kept');
SELECT is(
  (SELECT submitted_by FROM public.product_submissions WHERE id IN
   (SELECT id FROM account_submissions WHERE submitted_by = '20000000-0000-0000-0000-000000000002')),
  NULL::UUID, 'caller submissions are anonymized');
SELECT is((SELECT count(*) FROM public.submission_tokens WHERE submission_id IN
  (SELECT id FROM account_submissions WHERE submitted_by = '20000000-0000-0000-0000-000000000002')),
  1::BIGINT, 'caller tokens remain');
SELECT is((SELECT count(*) FROM public.submission_audit WHERE submission_id IN
  (SELECT id FROM account_submissions WHERE submitted_by = '20000000-0000-0000-0000-000000000002')),
  1::BIGINT, 'caller audit rows remain');

SELECT results_eq($$ SELECT id FROM auth.users WHERE id = '20000000-0000-0000-0000-000000000003' $$,
  $$ VALUES ('20000000-0000-0000-0000-000000000003'::UUID) $$, 'other account remains');
SELECT results_eq($$ SELECT first_name FROM public.skin_profiles $$,
  $$ VALUES ('Keep'::TEXT) $$, 'other profile remains');
SELECT results_eq($$ SELECT id FROM public.product_submissions WHERE submitted_by = '20000000-0000-0000-0000-000000000003' $$,
  $$ SELECT id FROM account_submissions WHERE submitted_by = '20000000-0000-0000-0000-000000000003' $$,
  'other submissions remain linked');
SELECT is((SELECT count(*) FROM public.submission_tokens WHERE submission_id IN
  (SELECT id FROM account_submissions WHERE submitted_by = '20000000-0000-0000-0000-000000000003')),
  1::BIGINT, 'other tokens remain');
SELECT is((SELECT count(*) FROM public.submission_audit WHERE submission_id IN
  (SELECT id FROM account_submissions WHERE submitted_by = '20000000-0000-0000-0000-000000000003')),
  1::BIGINT, 'other audit rows remain');

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"20000000-0000-0000-0000-000000000007","role":"authenticated"}';
SELECT lives_ok($$ SELECT public.delete_my_account() $$, 'account with scan photos is deleted');
RESET ROLE;

SELECT is_empty($$ SELECT id FROM auth.users WHERE id = '20000000-0000-0000-0000-000000000007' $$,
  'scan photo account auth row is deleted');
SELECT results_eq(
  $$ SELECT label_photo_path, front_photo_path FROM public.product_submissions
     WHERE id IN (SELECT id FROM account_submissions WHERE submitted_by = '20000000-0000-0000-0000-000000000007') $$,
  $$ SELECT label_photo_path::TEXT, front_photo_path::TEXT FROM account_submissions
     WHERE submitted_by = '20000000-0000-0000-0000-000000000007' $$,
  'scan photo paths are preserved after account deletion');
SELECT is(
  (SELECT submitted_by FROM public.product_submissions WHERE id IN
   (SELECT id FROM account_submissions WHERE submitted_by = '20000000-0000-0000-0000-000000000007')),
  NULL::UUID, 'scan submission is anonymized');
SELECT results_eq(
  $$ SELECT count(*)::INTEGER FROM storage.objects
     WHERE bucket_id = 'product-submission-photos'
       AND name LIKE '20000000-0000-0000-0000-000000000007/%' $$,
  $$ VALUES (2) $$, 'storage objects remain after account deletion');

ALTER TABLE public.product_submissions RENAME COLUMN submitted_by TO saved_submitted_by;
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"20000000-0000-0000-0000-000000000005","role":"authenticated"}';
SELECT lives_ok($$ SELECT public.delete_my_account() $$, 'submissions without submitted_by are skipped');
RESET ROLE;
ALTER TABLE public.product_submissions RENAME COLUMN saved_submitted_by TO submitted_by;

ALTER TABLE public.product_submissions RENAME TO saved_product_submissions;
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"20000000-0000-0000-0000-000000000006","role":"authenticated"}';
SELECT lives_ok($$ SELECT public.delete_my_account() $$, 'absent submissions table is skipped');
RESET ROLE;
ALTER TABLE public.saved_product_submissions RENAME TO product_submissions;
SELECT is_empty($$ SELECT id FROM auth.users WHERE id IN
  ('20000000-0000-0000-0000-000000000005', '20000000-0000-0000-0000-000000000006') $$,
  'accounts are deleted despite submissions schema drift');
SELECT results_eq(
  $$ SELECT (SELECT count(*) FROM public.products), (SELECT count(*) FROM public.brands),
            (SELECT count(*) FROM public.ingredients) $$,
  $$ SELECT products, brands, ingredients FROM catalog_before $$, 'catalog rows remain');

SELECT is(
  (SELECT confdeltype FROM pg_constraint WHERE conname = 'product_submissions_submitted_by_fkey'),
  'n'::"char", 'FK to auth.users uses ON DELETE SET NULL');

SELECT lives_ok(
  $$ INSERT INTO public.product_submissions
     (brand_name, product_name, raw_ingredient_text, submitted_by,
      label_photo_path, front_photo_path)
     VALUES ('Test', 'Orphan', 'Water', NULL,
             '20000000-0000-0000-0000-000000000007/50000000-0000-0000-0000-000000000001/label.jpg',
             '20000000-0000-0000-0000-000000000007/50000000-0000-0000-0000-000000000001/front.jpg') $$,
  'anonymous submission with photo paths passes check constraint');

SELECT * FROM finish();
ROLLBACK;
