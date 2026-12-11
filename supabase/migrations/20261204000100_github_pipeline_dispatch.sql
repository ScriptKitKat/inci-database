CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net WITH SCHEMA extensions;

CREATE OR REPLACE FUNCTION public.dispatch_submission_pipeline()
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_token TEXT;
BEGIN
  SELECT s.decrypted_secret INTO v_token
    FROM vault.decrypted_secrets s
   WHERE s.name = 'github_actions_token'
   LIMIT 1;
  IF coalesce(v_token, '') = '' THEN
    RETURN;
  END IF;
  PERFORM net.http_post(
    url := 'https://api.github.com/repos/ScriptKitKat/inci-database/actions/workflows/submission-pipeline.yml/dispatches',
    body := pg_catalog.jsonb_build_object('ref', 'main'),
    headers := pg_catalog.jsonb_build_object(
      'Accept', 'application/vnd.github+json',
      'Authorization', 'Bearer ' || v_token,
      'X-GitHub-Api-Version', '2022-11-28',
      'User-Agent', 'inci-database-pg-cron',
      'Content-Type', 'application/json'
    )
  );
END;
$$;

REVOKE ALL ON FUNCTION public.dispatch_submission_pipeline() FROM PUBLIC, anon, authenticated, service_role;

SELECT cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'dispatch-submission-pipeline';
SELECT cron.schedule('dispatch-submission-pipeline', '17 * * * *', 'select public.dispatch_submission_pipeline()');
