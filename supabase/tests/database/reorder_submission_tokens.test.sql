BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT no_plan();
INSERT INTO auth.users(id,email) VALUES ('83000000-0000-0000-0000-000000000001','curator-reorder@example.test');
SELECT set_config('request.jwt.claims','{"sub":"83000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"glowly_curator":true}}',true);
INSERT INTO submissions(id,brand_name,product_name,raw_ingredient_text,fingerprint,status) VALUES
 ('84000000-0000-0000-0000-000000000001','Test','Reorder','Water','reorder-ready','ready'),
 ('84000000-0000-0000-0000-000000000002','Test','Other','Water','reorder-other','ready'),
 ('84000000-0000-0000-0000-000000000003','Test','Approved','Water','reorder-approved','approved'),
 ('84000000-0000-0000-0000-000000000004','Test','Pending','Water','reorder-pending','pending');
INSERT INTO submission_tokens(submission_id,position,raw_text,normalized) VALUES
 ('84000000-0000-0000-0000-000000000001',0,'Water','water'),
 ('84000000-0000-0000-0000-000000000001',2,'Glycerin','glycerin'),
 ('84000000-0000-0000-0000-000000000001',5,'Retinol','retinol'),
 ('84000000-0000-0000-0000-000000000002',0,'Niacinamide','niacinamide'),
 ('84000000-0000-0000-0000-000000000003',0,'Water','water'),
 ('84000000-0000-0000-0000-000000000004',0,'Water','water'),
 ('84000000-0000-0000-0000-000000000004',1,'Glycerin','glycerin');
CREATE TEMP TABLE reorder_ids AS SELECT id, raw_text, submission_id FROM submission_tokens;
GRANT SELECT ON reorder_ids TO authenticated;
SELECT reorder_submission_tokens('84000000-0000-0000-0000-000000000001', ARRAY[
  (SELECT id FROM reorder_ids WHERE raw_text='Retinol'),
  (SELECT id FROM reorder_ids WHERE raw_text='Water' AND submission_id='84000000-0000-0000-0000-000000000001'),
  (SELECT id FROM reorder_ids WHERE raw_text='Glycerin' AND submission_id='84000000-0000-0000-0000-000000000001')]);
SELECT results_eq(
  $$SELECT raw_text, position FROM submission_tokens WHERE submission_id='84000000-0000-0000-0000-000000000001' ORDER BY position$$,
  $$VALUES ('Retinol', 0), ('Water', 1), ('Glycerin', 2)$$,
  'reorder writes the requested order as contiguous positions despite gaps');
SELECT reorder_submission_tokens('84000000-0000-0000-0000-000000000001', ARRAY[
  (SELECT id FROM reorder_ids WHERE raw_text='Glycerin' AND submission_id='84000000-0000-0000-0000-000000000001'),
  (SELECT id FROM reorder_ids WHERE raw_text='Retinol'),
  (SELECT id FROM reorder_ids WHERE raw_text='Water' AND submission_id='84000000-0000-0000-0000-000000000001')]);
SELECT results_eq(
  $$SELECT raw_text FROM submission_tokens WHERE submission_id='84000000-0000-0000-0000-000000000001' ORDER BY position$$,
  $$VALUES ('Glycerin'), ('Retinol'), ('Water')$$,
  'a second reorder swaps positions without primary key collisions');
SELECT is((SELECT count(*)::int FROM audit_log WHERE entity_id='84000000-0000-0000-0000-000000000001' AND action='reorder_tokens'), 2, 'each reorder is audited');
SELECT throws_ok(
  $$SELECT reorder_submission_tokens('84000000-0000-0000-0000-000000000001', ARRAY[(SELECT id FROM reorder_ids WHERE raw_text='Retinol')])$$,
  'P0001', 'reorder every token exactly once', 'rejects a partial token list');
SELECT throws_ok(
  $$SELECT reorder_submission_tokens('84000000-0000-0000-0000-000000000001', ARRAY[
    (SELECT id FROM reorder_ids WHERE raw_text='Retinol'),
    (SELECT id FROM reorder_ids WHERE raw_text='Retinol'),
    (SELECT id FROM reorder_ids WHERE raw_text='Water' AND submission_id='84000000-0000-0000-0000-000000000001')])$$,
  'P0001', 'reorder every token exactly once', 'rejects duplicate token ids');
SELECT throws_ok(
  $$SELECT reorder_submission_tokens('84000000-0000-0000-0000-000000000001', ARRAY[
    (SELECT id FROM reorder_ids WHERE raw_text='Retinol'),
    (SELECT id FROM reorder_ids WHERE raw_text='Glycerin' AND submission_id='84000000-0000-0000-0000-000000000001'),
    (SELECT id FROM reorder_ids WHERE raw_text='Niacinamide')])$$,
  'P0001', 'reorder every token exactly once', 'rejects tokens from another submission');
SELECT throws_ok(
  $$SELECT reorder_submission_tokens('84000000-0000-0000-0000-000000000001', NULL)$$,
  'P0001', 'reorder every token exactly once', 'rejects a null token list');
SELECT throws_ok(
  $$SELECT reorder_submission_tokens('84000000-0000-0000-0000-000000000003', ARRAY[(SELECT id FROM reorder_ids WHERE submission_id='84000000-0000-0000-0000-000000000003')])$$,
  'P0001', 'ready or pending submission required', 'rejects reordering a decided submission');
SELECT results_eq(
  $$SELECT raw_text FROM submission_tokens WHERE submission_id='84000000-0000-0000-0000-000000000001' ORDER BY position$$,
  $$VALUES ('Glycerin'), ('Retinol'), ('Water')$$,
  'rejected reorders leave the saved order untouched');
SELECT reorder_submission_tokens('84000000-0000-0000-0000-000000000004', ARRAY[
  (SELECT id FROM reorder_ids WHERE raw_text='Glycerin' AND submission_id='84000000-0000-0000-0000-000000000004'),
  (SELECT id FROM reorder_ids WHERE raw_text='Water' AND submission_id='84000000-0000-0000-0000-000000000004')]);
SELECT results_eq(
  $$SELECT raw_text FROM submission_tokens WHERE submission_id='84000000-0000-0000-0000-000000000004' ORDER BY position$$,
  $$VALUES ('Glycerin'), ('Water')$$,
  'pending submissions can be reordered');
SELECT set_config('request.jwt.claims','{"sub":"83000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{}}',true);
SELECT throws_ok(
  $$SELECT reorder_submission_tokens('84000000-0000-0000-0000-000000000004', ARRAY[
    (SELECT id FROM reorder_ids WHERE raw_text='Water' AND submission_id='84000000-0000-0000-0000-000000000004'),
    (SELECT id FROM reorder_ids WHERE raw_text='Glycerin' AND submission_id='84000000-0000-0000-0000-000000000004')])$$,
  '42501', 'curator authentication required', 'non-curators cannot reorder tokens');
SELECT ok(NOT has_function_privilege('anon', 'public.reorder_submission_tokens(uuid,uuid[])', 'EXECUTE'), 'anon cannot execute reorder');
SELECT * FROM finish();
ROLLBACK;
