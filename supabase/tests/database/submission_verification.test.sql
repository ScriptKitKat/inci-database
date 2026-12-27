BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT no_plan();
SELECT has_column('public','submissions','check_status','check_status exists');
SELECT has_column('public','submissions','check_flags','check_flags exists');
SELECT has_column('public','submissions','checked_at','checked_at exists');
SELECT has_column('public','submissions','flags_acknowledged_at','flags_acknowledged_at exists');
SELECT has_column('public','submissions','flags_acknowledged_by','flags_acknowledged_by exists');
SELECT ok(NOT has_function_privilege('anon','acknowledge_submission_flags(uuid)','EXECUTE'),'anonymous acknowledgement forbidden');
SELECT ok(NOT has_function_privilege('service_role','acknowledge_submission_flags(uuid)','EXECUTE'),'worker cannot acknowledge');
SELECT ok(NOT has_function_privilege('authenticated','complete_submission_verification(uuid,timestamptz,jsonb,jsonb,uuid)','EXECUTE'),'curator cannot auto approve');
SELECT ok(NOT has_function_privilege('service_role','apply_submission_approval(uuid,uuid,jsonb,uuid,uuid,text,text,text,text)','EXECUTE'),'private approval cannot be invoked by worker');
INSERT INTO auth.users(id,email) VALUES ('91000000-0000-0000-0000-000000000001','checks@example.test');
SELECT set_config('request.jwt.claims','{"sub":"91000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"glowly_curator":true}}',true);
INSERT INTO ingredients(id,inci_name) VALUES
 ('92000000-0000-0000-0000-000000000001','Check Water'),
 ('92000000-0000-0000-0000-000000000002','Check Glycerin');
INSERT INTO ingredient_aliases(ingredient_id,alias,alias_normalized) VALUES ('92000000-0000-0000-0000-000000000002','Check Glycerol','check glycerol');
INSERT INTO submissions(id,brand_name,product_name,raw_ingredient_text,fingerprint,status) VALUES
 ('93000000-0000-0000-0000-000000000001','Check Brand','Review cream','Check Water','check-review','ready'),
 ('93000000-0000-0000-0000-000000000002','Check Brand','Auto cream','Check Water, Check Glycerin, Check Novel','check-auto','pending'),
 ('93000000-0000-0000-0000-000000000003','Check Brand','Fallback cream','Unknown','check-fallback','pending'),
 ('93000000-0000-0000-0000-000000000004','Check Brand','Sanity cream','Bad label','check-sanity','ready');
SELECT is((SELECT check_status FROM submissions WHERE id='93000000-0000-0000-0000-000000000001'),'unchecked','default unchecked');
SELECT throws_ok($$UPDATE submissions SET check_status='bad' WHERE id='93000000-0000-0000-0000-000000000001'$$,'23514',NULL,'status constrained');
INSERT INTO submission_tokens(submission_id,position,raw_text,normalized,resolution) VALUES
 ('93000000-0000-0000-0000-000000000001',0,'Check Water','check water','new'),
 ('93000000-0000-0000-0000-000000000001',1,'Check Glycerol','check glycerol','new');
SELECT recheck_submission('93000000-0000-0000-0000-000000000001');
SELECT is((SELECT check_status FROM submissions WHERE id='93000000-0000-0000-0000-000000000001'),'flagged','short unmatched list flagged');
SELECT throws_ok($$SELECT approve_submission('93000000-0000-0000-0000-000000000001','[{"position":0,"resolution":"new"},{"position":1,"resolution":"new"}]')$$,
 'P0001','Acknowledge submission flags before approval','approval blocks until acknowledgement');
SELECT set_config('request.jwt.claims','{"sub":"91000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{}}',true);
SELECT throws_ok($$SELECT acknowledge_submission_flags('93000000-0000-0000-0000-000000000001')$$,'42501','curator authentication required','non-curator cannot acknowledge');
SELECT set_config('request.jwt.claims','{"sub":"91000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"glowly_curator":true}}',true);
SELECT acknowledge_submission_flags('93000000-0000-0000-0000-000000000001');
SELECT recheck_submission('93000000-0000-0000-0000-000000000001');
SELECT ok((SELECT flags_acknowledged_at IS NOT NULL AND flags_acknowledged_by='91000000-0000-0000-0000-000000000001' FROM submissions WHERE id='93000000-0000-0000-0000-000000000001'),'unchanged recheck retains acknowledgement');
UPDATE submission_tokens SET raw_text='Warnings: keep away from eyes' WHERE submission_id='93000000-0000-0000-0000-000000000001' AND position=0;
SELECT recheck_submission('93000000-0000-0000-0000-000000000001');
SELECT ok((SELECT flags_acknowledged_at IS NULL AND flags_acknowledged_by IS NULL FROM submissions WHERE id='93000000-0000-0000-0000-000000000001'),'changed flags clear acknowledgement');
UPDATE submission_tokens SET raw_text='Check Water' WHERE submission_id='93000000-0000-0000-0000-000000000001' AND position=0;
SELECT recheck_submission('93000000-0000-0000-0000-000000000001');
SELECT acknowledge_submission_flags('93000000-0000-0000-0000-000000000001');
SELECT lives_ok($$SELECT approve_submission('93000000-0000-0000-0000-000000000001','[{"position":0,"resolution":"new"},{"position":1,"resolution":"new"}]')$$,'new resolutions reuse canonical and alias names');
SELECT results_eq($$SELECT ingredient_id,resolution FROM submission_tokens WHERE submission_id='93000000-0000-0000-0000-000000000001' ORDER BY position$$,
 $$VALUES ('92000000-0000-0000-0000-000000000001'::uuid,'matched'),('92000000-0000-0000-0000-000000000002'::uuid,'matched')$$,'reused ingredients become matched');
INSERT INTO submission_jobs(submission_id,locked_at) VALUES
 ('93000000-0000-0000-0000-000000000002','2026-12-27T00:00:00Z'),
 ('93000000-0000-0000-0000-000000000003','2026-12-27T00:00:00Z');
SELECT set_config('request.jwt.claims','{"role":"service_role"}',true);
SELECT throws_ok($$SELECT complete_submission_verification('93000000-0000-0000-0000-000000000002','2026-12-26T00:00:00Z','[{"position":0,"raw_text":"Check Water"}]')$$,'P0001','stale worker claim','stale worker cannot write checks or approve');
SELECT lives_ok($$SELECT complete_submission_verification('93000000-0000-0000-0000-000000000002','2026-12-27T00:00:00Z','[
 {"position":0,"raw_text":"Check Water","suggested_ingredient_id":"92000000-0000-0000-0000-000000000001","suggestion_source":"exact","evidence":{}},
 {"position":1,"raw_text":"Check Glycerol","suggested_ingredient_id":"92000000-0000-0000-0000-000000000002","suggestion_source":"alias","evidence":{}},
 {"position":2,"raw_text":"Check Novel","evidence":{"catalog_match_source":"fuzzy","cosing_record":{"substanceId":"999999123","inciName":"Check Novel","casNo":"123-45-6","ecNo":"123","functionName":["HUMECTANT"],"otherNames":["Check Novel Alias"]}}}
 ]')$$,'clean complete evidence auto approves');
SELECT is((SELECT check_status FROM submissions WHERE id='93000000-0000-0000-0000-000000000002'),'clean','zero flags clean');
SELECT is((SELECT status FROM submissions WHERE id='93000000-0000-0000-0000-000000000002'),'approved','auto approved live');
SELECT ok((SELECT verified_at IS NOT NULL AND cas_no='123-45-6' FROM ingredients WHERE inci_name='Check Novel'),'CosIng ingredient created verified with metadata');
SELECT is((SELECT count(*)::int FROM ingredient_sources s JOIN ingredients i ON i.id=s.ingredient_id WHERE i.inci_name='Check Novel' AND supports='existence'),1,'verified ingredient has authoritative source');
SELECT is((SELECT count(*)::int FROM product_formulas WHERE submission_id='93000000-0000-0000-0000-000000000002'),1,'one live formula');
SELECT is((SELECT count(*)::int FROM audit_log WHERE entity_id='93000000-0000-0000-0000-000000000002' AND action='auto_approved'),1,'auto approval audit');
SELECT lives_ok($$SELECT complete_submission_verification('93000000-0000-0000-0000-000000000003','2026-12-27T00:00:00Z','[{"position":0,"raw_text":"Unknown","evidence":{}}]')$$,'unverifiable token falls back');
SELECT is((SELECT status FROM submissions WHERE id='93000000-0000-0000-0000-000000000003'),'ready','fallback ready');
SELECT is((SELECT resolution FROM submission_tokens WHERE submission_id='93000000-0000-0000-0000-000000000003'),'new','unresolved token preselected new');
INSERT INTO submission_tokens(submission_id,position,raw_text,normalized,suggestion_source) VALUES
 ('93000000-0000-0000-0000-000000000004',0,'Directions: apply to your face. Rinse well','directions','llm'),
 ('93000000-0000-0000-0000-000000000004',1,'12345!!!','noise',NULL),
 ('93000000-0000-0000-0000-000000000004',2,'Open (','open',NULL),
 ('93000000-0000-0000-0000-000000000004',3,'Open (','open',NULL),
 ('93000000-0000-0000-0000-000000000004',4,'WaterGlycerin','waterglycerin',NULL);
SELECT recheck_submission('93000000-0000-0000-0000-000000000004');
SELECT ok((SELECT check_flags @> '[{"code":"prose_token","severity":"high","token_positions":[0]},{"code":"header_or_footer_text","severity":"medium","token_positions":[0]},{"code":"noise_token","severity":"medium","token_positions":[1]},{"code":"unbalanced_parens","severity":"low","token_positions":[2]},{"code":"duplicate_token","severity":"low","token_positions":[2,3]},{"code":"llm_match","severity":"low","token_positions":[0]},{"code":"possible_glued_token","severity":"medium","token_positions":[4]}]' FROM submissions WHERE id='93000000-0000-0000-0000-000000000004'),'sanity flags include severity and token positions');
SELECT ok((SELECT checked_at IS NOT NULL FROM submissions WHERE id='93000000-0000-0000-0000-000000000004'),'checked timestamp set');
INSERT INTO submissions(id,brand_name,product_name,raw_ingredient_text,fingerprint,status) VALUES
 ('93000000-0000-0000-0000-000000000005','Check Brand','Web cream','Check Water, Check Glycerol, Check Web Novel','check-web','pending'),
 ('93000000-0000-0000-0000-000000000006','Check Brand','Incomplete cream','Check Water, Check Glycerol, Unknown','check-incomplete','pending'),
 ('93000000-0000-0000-0000-000000000007','Check Brand','Large cream','Large','check-large','ready');
INSERT INTO submission_jobs(submission_id,locked_at) VALUES
 ('93000000-0000-0000-0000-000000000005','2026-12-27T00:00:00Z'),
 ('93000000-0000-0000-0000-000000000006','2026-12-27T00:00:00Z');
SELECT complete_submission_verification('93000000-0000-0000-0000-000000000005','2026-12-27T00:00:00Z','[
 {"position":0,"raw_text":"Check Water","suggested_ingredient_id":"92000000-0000-0000-0000-000000000001","suggestion_source":"exact"},
 {"position":1,"raw_text":"Check Glycerol","suggested_ingredient_id":"92000000-0000-0000-0000-000000000002","suggestion_source":"alias"},
 {"position":2,"raw_text":"Check Web Novel","evidence":{"cosing_record":{"substanceId":"999999124","inciName":"Check Web Novel"}}}
 ]','[{"code":"web_mismatch","severity":"high","message":"Official page ingredients differ","token_positions":[]},{"code":"photo_mismatch","severity":"high","message":"Photo label differs","token_positions":[]}]');
SELECT is((SELECT status FROM submissions WHERE id='93000000-0000-0000-0000-000000000005'),'ready','web mismatch prevents automatic approval despite complete matches');
SELECT ok(NOT EXISTS(SELECT 1 FROM ingredients WHERE inci_name='Check Web Novel'),'flagged intake creates no ingredients');
SELECT recheck_submission('93000000-0000-0000-0000-000000000005');
SELECT ok((SELECT check_flags @> '[{"code":"web_mismatch"}]' FROM submissions WHERE id='93000000-0000-0000-0000-000000000005'),'deterministic recheck retains external mismatch evidence');
SELECT set_config('request.jwt.claims','{"sub":"91000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"glowly_curator":true}}',true);
SELECT acknowledge_submission_flags('93000000-0000-0000-0000-000000000005');
SELECT recheck_submission('93000000-0000-0000-0000-000000000005');
SELECT ok((SELECT flags_acknowledged_at IS NOT NULL FROM submissions WHERE id='93000000-0000-0000-0000-000000000005'),'external flag order stays stable across deterministic rechecks');
SELECT set_config('request.jwt.claims','{"role":"service_role"}',true);
SELECT complete_submission_verification('93000000-0000-0000-0000-000000000006','2026-12-27T00:00:00Z','[
 {"position":0,"raw_text":"Check Water","suggested_ingredient_id":"92000000-0000-0000-0000-000000000001","suggestion_source":"exact"},
 {"position":1,"raw_text":"Check Glycerol","suggested_ingredient_id":"92000000-0000-0000-0000-000000000002","suggestion_source":"alias"},
 {"position":2,"raw_text":"Unknown"}]');
SELECT is((SELECT check_status FROM submissions WHERE id='93000000-0000-0000-0000-000000000006'),'clean','low unmatched share can pass sanity checks');
SELECT is((SELECT status FROM submissions WHERE id='93000000-0000-0000-0000-000000000006'),'ready','clean list still requires every token verified for automatic approval');
INSERT INTO submission_tokens(submission_id,position,raw_text,normalized) SELECT
 '93000000-0000-0000-0000-000000000007', n, 'Large token ' || n, 'large token ' || n FROM generate_series(0,80) n;
SELECT recheck_submission('93000000-0000-0000-0000-000000000007');
SELECT ok((SELECT check_flags @> '[{"code":"too_many_tokens","severity":"medium"}]' FROM submissions WHERE id='93000000-0000-0000-0000-000000000007'),'large list flagged');
UPDATE submissions SET product_name='Auto cream' WHERE id='93000000-0000-0000-0000-000000000004';
SELECT recheck_submission('93000000-0000-0000-0000-000000000004');
SELECT ok((SELECT check_flags @> '[{"code":"known_product_mismatch","severity":"high"}]' FROM submissions WHERE id='93000000-0000-0000-0000-000000000004'),'catalog product ingredient mismatch detected');
SELECT set_config('request.jwt.claims','{"sub":"91000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"glowly_curator":true}}',true);
SELECT throws_ok($$SELECT complete_submission_verification('93000000-0000-0000-0000-000000000006',now(),'[]')$$,'42501','service role required','worker RPC checks role internally');
SELECT save_submission_draft('93000000-0000-0000-0000-000000000004','94000000-0000-0000-0000-000000000001',1,
 jsonb_build_object('brand',NULL,'productName','Auto cream','barcode','','tokens',
 (SELECT jsonb_agg(jsonb_build_object('id',id,'position',position,'raw_text',raw_text,'resolution','new','ingredient_id',NULL,'is_optional',false) ORDER BY position)
 FROM submission_tokens WHERE submission_id='93000000-0000-0000-0000-000000000004')));
SELECT acknowledge_submission_flags('93000000-0000-0000-0000-000000000004');
SELECT save_submission_draft('93000000-0000-0000-0000-000000000004','94000000-0000-0000-0000-000000000001',2,
 jsonb_build_object('brand',NULL,'productName','Auto cream','barcode','','tokens',
 (SELECT jsonb_agg(jsonb_build_object('id',id,'position',position,'raw_text',CASE WHEN position=0 THEN 'Plain token' ELSE raw_text END,
 'resolution','new','ingredient_id',NULL,'is_optional',false) ORDER BY position)
 FROM submission_tokens WHERE submission_id='93000000-0000-0000-0000-000000000004')));
SELECT ok((SELECT flags_acknowledged_at IS NULL FROM submissions WHERE id='93000000-0000-0000-0000-000000000004'),'saving edited text rechecks and resets acknowledgement');
SELECT ok(NOT (SELECT check_flags @> '[{"code":"prose_token"}]' FROM submissions WHERE id='93000000-0000-0000-0000-000000000004'),'editing text removes stale text flags');
SELECT acknowledge_submission_flags('93000000-0000-0000-0000-000000000004');
SELECT approve_submission('93000000-0000-0000-0000-000000000004',
 (SELECT jsonb_agg(jsonb_build_object('position',position,'resolution','new')) FROM submission_tokens WHERE submission_id='93000000-0000-0000-0000-000000000004'));
SELECT is((SELECT origin_submission_id FROM ingredients WHERE inci_name='Plain token'),'93000000-0000-0000-0000-000000000004'::uuid,'new unverified ingredient records originating submission');
SELECT is((SELECT origin_submission_id FROM ingredients WHERE inci_name='Check Novel'),'93000000-0000-0000-0000-000000000002'::uuid,'automatic ingredient creation records origin');
SELECT ok((SELECT origin_submission_id IS NULL FROM ingredients WHERE id='92000000-0000-0000-0000-000000000001'),'name reuse does not overwrite origin');
INSERT INTO submissions(id,brand_name,product_name,raw_ingredient_text,fingerprint,status) VALUES
 ('93000000-0000-0000-0000-000000000008','Atomic Brand','Atomic cream','Atomic One,Atomic Two,Atomic Three','check-atomic','pending'),
 ('93000000-0000-0000-0000-000000000009','Check Brand','Ambiguous cream','Check Shared','check-ambiguous','ready');
INSERT INTO submission_jobs(submission_id,locked_at) VALUES ('93000000-0000-0000-0000-000000000008','2026-12-27T00:00:00Z');
SELECT set_config('request.jwt.claims','{"role":"service_role"}',true);
SELECT throws_ok($$SELECT complete_submission_verification('93000000-0000-0000-0000-000000000008','2026-12-27T00:00:00Z','[
 {"position":0,"raw_text":"Atomic One","evidence":{"cosing_record":{"substanceId":"999999125","inciName":"Atomic One"}}},
 {"position":1,"raw_text":"Atomic Two","evidence":{"cosing_record":{"substanceId":"999999126","inciName":"Atomic Two"}}},
 {"position":2,"raw_text":"Atomic Three","evidence":{"cosing_record":{"substanceId":"bad","inciName":"Atomic Three"}}}
 ]')$$,'P0001','valid CosIng identity required','invalid final CosIng record rolls back entire automatic transaction');
SELECT ok(NOT EXISTS(SELECT 1 FROM ingredients WHERE inci_name IN ('Atomic One','Atomic Two','Atomic Three')),'automatic failure leaves no partially created ingredients');
SELECT is((SELECT check_status FROM submissions WHERE id='93000000-0000-0000-0000-000000000008'),'unchecked','automatic failure rolls back check results');
SELECT is((SELECT status FROM submissions WHERE id='93000000-0000-0000-0000-000000000008'),'pending','automatic failure rolls back ready transition');
SELECT set_config('request.jwt.claims','{"sub":"91000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"glowly_curator":true}}',true);
INSERT INTO ingredient_aliases(ingredient_id,alias,alias_normalized) VALUES
 ('92000000-0000-0000-0000-000000000001','Check Shared','check shared'),
 ('92000000-0000-0000-0000-000000000002','Check Shared','check shared');
INSERT INTO submission_tokens(submission_id,position,raw_text,normalized) VALUES ('93000000-0000-0000-0000-000000000009',0,'Check Shared','check shared');
SELECT throws_ok($$SELECT approve_submission('93000000-0000-0000-0000-000000000009','[{"position":0,"resolution":"new"}]')$$,
 'P0001','Ingredient alias is ambiguous; choose an existing match','ambiguous name reuse requires an explicit match');
SELECT * FROM finish();
ROLLBACK;
