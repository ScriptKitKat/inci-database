BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT plan(10);

SELECT has_function('public', 'dispatch_submission_pipeline', ARRAY[]::TEXT[],
  'dispatch function exists');
SELECT ok(NOT has_function_privilege('anon', 'public.dispatch_submission_pipeline()', 'EXECUTE'),
  'anon cannot execute');
SELECT ok(NOT has_function_privilege('authenticated', 'public.dispatch_submission_pipeline()', 'EXECUTE'),
  'authenticated cannot execute');
SELECT ok(NOT has_function_privilege('service_role', 'public.dispatch_submission_pipeline()', 'EXECUTE'),
  'service_role cannot execute');
SELECT is((SELECT prosecdef FROM pg_proc WHERE oid = 'public.dispatch_submission_pipeline()'::regprocedure),
  true, 'dispatch runs as the definer');
SELECT is((SELECT proconfig FROM pg_proc WHERE oid = 'public.dispatch_submission_pipeline()'::regprocedure),
  ARRAY['search_path=""'], 'search path is empty');

SELECT is_empty($$ SELECT 1 FROM vault.decrypted_secrets WHERE name = 'github_actions_token' $$,
  'github token secret is absent in the test database');

CREATE TEMP TABLE queued_before AS SELECT count(*) AS n FROM net.http_request_queue;
SELECT lives_ok($$ SELECT public.dispatch_submission_pipeline() $$,
  'dispatch without a token does not fail');
SELECT is((SELECT count(*) FROM net.http_request_queue), (SELECT n FROM queued_before),
  'dispatch without a token queues no request');

SELECT results_eq(
  $$ SELECT schedule, command, active FROM cron.job WHERE jobname = 'dispatch-submission-pipeline' $$,
  $$ VALUES ('17 * * * *'::TEXT, 'select public.dispatch_submission_pipeline()'::TEXT, true) $$,
  'dispatch cron job runs hourly at minute 17');

SELECT * FROM finish();
ROLLBACK;
