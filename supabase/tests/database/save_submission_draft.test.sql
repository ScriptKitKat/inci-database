BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT no_plan();
INSERT INTO auth.users(id,email) VALUES ('85000000-0000-0000-0000-000000000001','curator-draft@example.test');
SELECT set_config('request.jwt.claims','{"sub":"85000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"glowly_curator":true}}',true);
INSERT INTO submissions(id,brand_name,product_name,raw_ingredient_text,fingerprint,status) VALUES
 ('86000000-0000-0000-0000-000000000001','Draft brand','Cream','Water','draft-ready','ready'),
 ('86000000-0000-0000-0000-000000000002','Other','Other','Water','draft-other','ready');
INSERT INTO submission_tokens(id,submission_id,position,raw_text,normalized,evidence) VALUES
 ('87000000-0000-0000-0000-000000000001','86000000-0000-0000-0000-000000000001',0,'Water','water','{"source":"label"}'),
 ('87000000-0000-0000-0000-000000000002','86000000-0000-0000-0000-000000000001',2,'Delete','delete',NULL),
 ('87000000-0000-0000-0000-000000000003','86000000-0000-0000-0000-000000000001',5,'Glycerin','glycerin',NULL),
 ('87000000-0000-0000-0000-000000000004','86000000-0000-0000-0000-000000000002',0,'Other','other',NULL);
CREATE TEMP TABLE draft_payload AS SELECT '{"brand":{"name":"Draft brand"},"productName":"Edited cream","barcode":"123","tokens":[
 {"id":"87000000-0000-0000-0000-000000000003","position":0,"raw_text":"Glycerin edited","resolution":"new","ingredient_id":null,"is_optional":false},
 {"id":"87000000-0000-0000-0000-000000000001","position":1,"raw_text":"Water","resolution":"new","ingredient_id":null,"is_optional":true},
 {"id":"87000000-0000-0000-0000-000000000005","position":2,"raw_text":"Added","resolution":"junk","ingredient_id":null,"is_optional":false}]}'::jsonb AS draft;
GRANT SELECT ON draft_payload TO authenticated;
SELECT lives_ok($$SELECT save_submission_draft('86000000-0000-0000-0000-000000000001','88000000-0000-0000-0000-000000000001',1,(SELECT draft FROM draft_payload))$$,'saves all edits together');
SELECT results_eq($$SELECT raw_text,position,resolution FROM submission_tokens WHERE submission_id='86000000-0000-0000-0000-000000000001' ORDER BY position$$,
 $$VALUES ('Glycerin edited',0,'new'),('Water',1,'new'),('Added',2,'junk')$$,'reorders edits deletes and adds with contiguous positions');
SELECT is((SELECT evidence FROM submission_tokens WHERE id='87000000-0000-0000-0000-000000000001'),'{"source":"label","is_optional":true}'::jsonb,'preserves evidence and optional flag');
SELECT acknowledge_submission_flags('86000000-0000-0000-0000-000000000001');
SELECT is((SELECT curator_draft->>'productName' FROM submissions WHERE id='86000000-0000-0000-0000-000000000001'),'Edited cream','persists identity without changing the product before approval');
SELECT save_submission_draft('86000000-0000-0000-0000-000000000001','88000000-0000-0000-0000-000000000001',1,(SELECT draft FROM draft_payload));
SELECT save_submission_draft('86000000-0000-0000-0000-000000000001','88000000-0000-0000-0000-000000000001',0,(SELECT draft FROM draft_payload));
SELECT is((SELECT count(*)::int FROM audit_log WHERE entity_id='86000000-0000-0000-0000-000000000001' AND action='save_draft'),1,'repeated and stale revisions do not apply twice');
SELECT throws_ok($$SELECT save_submission_draft('86000000-0000-0000-0000-000000000001','88000000-0000-0000-0000-000000000001',2,(SELECT jsonb_set(draft,'{tokens,2,id}','"87000000-0000-0000-0000-000000000004"') FROM draft_payload))$$,
 'P0001','invalid token ids','rejects tokens belonging to another submission');
SELECT throws_ok($$SELECT save_submission_draft('86000000-0000-0000-0000-000000000001','88000000-0000-0000-0000-000000000001',2,(SELECT jsonb_set(draft,'{tokens,2,id}','"87000000-0000-0000-0000-000000000001"') FROM draft_payload))$$,
 'P0001','invalid token ids','rejects duplicate ids');
SELECT throws_ok($$SELECT save_submission_draft('86000000-0000-0000-0000-000000000001','88000000-0000-0000-0000-000000000001',2,(SELECT jsonb_set(draft,'{tokens,1,raw_text}','""') FROM draft_payload))$$,
 'P0001','invalid ingredient row','rejects empty labels');
SELECT throws_ok($$SELECT save_submission_draft('86000000-0000-0000-0000-000000000001','88000000-0000-0000-0000-000000000001',2,(SELECT jsonb_set(draft,'{tokens,1,position}','4') FROM draft_payload))$$,
 'P0001','contiguous token positions required','rejects invalid positions');
SELECT throws_ok($$SELECT save_submission_draft('86000000-0000-0000-0000-000000000001','88000000-0000-0000-0000-000000000001',2,(SELECT jsonb_set(draft,'{tokens,0,resolution}','"pending"') FROM draft_payload),true)$$,
 'P0001','resolve every token','failed approval rolls back draft and approval together');
SELECT is((SELECT resolution FROM submission_tokens WHERE id='87000000-0000-0000-0000-000000000003'),'new','failed approval preserves previous tokens');
SELECT is((SELECT revision::int FROM submission_draft_revisions WHERE submission_id='86000000-0000-0000-0000-000000000001'),1,'failed approval preserves saved revision');
SELECT lives_ok($$SELECT save_submission_draft('86000000-0000-0000-0000-000000000001','88000000-0000-0000-0000-000000000001',2,(SELECT draft FROM draft_payload),true)$$,'applies draft and approves atomically');
SELECT is((SELECT status FROM submissions WHERE id='86000000-0000-0000-0000-000000000001'),'approved','submission approved');
SELECT results_eq($$SELECT raw_text,position,is_optional FROM product_ingredients WHERE formula_id=(SELECT id FROM product_formulas WHERE submission_id='86000000-0000-0000-0000-000000000001') ORDER BY position$$,
 $$VALUES ('Glycerin edited',0,false),('Water',1,true)$$,'approval uses final order labels resolutions and optional flags');
SELECT is((SELECT name FROM products WHERE id=(SELECT product_id FROM submissions WHERE id='86000000-0000-0000-0000-000000000001')),'Edited cream','approval uses edited identity');
SELECT lives_ok($$SELECT save_submission_draft('86000000-0000-0000-0000-000000000001','88000000-0000-0000-0000-000000000001',2,(SELECT draft FROM draft_payload),true)$$,'repeated approval returns its result');
SELECT is((SELECT count(*)::int FROM product_formulas WHERE submission_id='86000000-0000-0000-0000-000000000001'),1,'approval retry does not create another formula');
SELECT throws_ok($$SELECT save_submission_draft('86000000-0000-0000-0000-000000000001','88000000-0000-0000-0000-000000000002',1,(SELECT draft FROM draft_payload))$$,
 'P0001','ready or pending submission required','new drafts cannot edit closed submissions');
SELECT save_submission_draft('86000000-0000-0000-0000-000000000002','88000000-0000-0000-0000-000000000002',1,'{"brand":null,"productName":"","barcode":"","tokens":[]}');
SELECT is((SELECT count(*)::int FROM submission_tokens WHERE submission_id='86000000-0000-0000-0000-000000000002'),0,'drafts can delete all rows and retain incomplete identity');
INSERT INTO submission_tokens(id,submission_id,position,raw_text,normalized) VALUES
 ('87000000-0000-0000-0000-000000000004','86000000-0000-0000-0000-000000000002',0,'Original','original');
SELECT lives_ok($$SELECT save_submission_draft('86000000-0000-0000-0000-000000000002','88000000-0000-0000-0000-000000000002',2,
 '{"brand":null,"productName":"","barcode":"","tokens":[
 {"id":"87000000-0000-0000-0000-000000000008","position":0,"raw_text":"First added","resolution":"new","ingredient_id":null,"is_optional":false},
 {"id":"87000000-0000-0000-0000-000000000009","position":1,"raw_text":"Second added","resolution":"new","ingredient_id":null,"is_optional":false},
 {"id":"87000000-0000-0000-0000-000000000004","position":2,"raw_text":"Original","resolution":"pending","ingredient_id":null,"is_optional":false}]}')$$,
 'adding rows before an existing row avoids temporary position collisions');
SELECT results_eq($$SELECT raw_text, position FROM submission_tokens WHERE submission_id='86000000-0000-0000-0000-000000000002' ORDER BY position$$,
 $$VALUES ('First added',0),('Second added',1),('Original',2)$$,'existing row moves past all new rows');
SELECT set_config('request.jwt.claims','{"sub":"85000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{}}',true);
SELECT throws_ok($$SELECT save_submission_draft('86000000-0000-0000-0000-000000000002','88000000-0000-0000-0000-000000000002',2,(SELECT draft FROM draft_payload))$$,
 '42501','curator authentication required','non-curators cannot save drafts');
SELECT ok(NOT has_function_privilege('anon','public.save_submission_draft(uuid,uuid,bigint,jsonb,boolean)','EXECUTE'),'anonymous callers cannot save drafts');
SELECT ok(NOT has_table_privilege('authenticated','public.submission_draft_revisions','INSERT'),'revision deduplication cannot be bypassed by direct writes');
SELECT * FROM finish();
ROLLBACK;
