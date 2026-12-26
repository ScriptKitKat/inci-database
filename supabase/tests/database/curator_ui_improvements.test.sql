BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT no_plan();
INSERT INTO auth.users(id,email) VALUES ('81000000-0000-0000-0000-000000000001','curator-improvements@example.test');
SELECT set_config('request.jwt.claims','{"sub":"81000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"glowly_curator":true}}',true);
CREATE TEMP TABLE improvement_ids(key text PRIMARY KEY, id uuid);
INSERT INTO improvement_ids VALUES ('titanium',create_ingredient('TITANIUM DIOXIDE')),('colorant',create_ingredient('CI 77891')),('niacinamide',create_ingredient('NIACINAMIDE'));
SELECT add_ingredient_alias((SELECT id FROM improvement_ids WHERE key='niacinamide'),'Vitamin B3');
SELECT is((SELECT ingredient_id FROM search_ingredient_catalog('dioxide titanium',1)),(SELECT id FROM improvement_ids WHERE key='titanium'),'catalog supports unordered INCI words');
SELECT is((SELECT ingredient_id FROM search_ingredient_catalog('b3 vitamin',1)),(SELECT id FROM improvement_ids WHERE key='niacinamide'),'catalog supports unordered alias words');
SELECT is((SELECT match_source FROM search_ingredient_catalog('vitamin b3',1)),'alias','exact alias source remains compatible');
INSERT INTO submissions(id,brand_name,product_name,raw_ingredient_text,fingerprint,status) VALUES
 ('82000000-0000-0000-0000-000000000001','Test','Ready','Water','improvements-ready','ready'),
 ('82000000-0000-0000-0000-000000000002','Test','Pending','Water','improvements-pending','pending');
INSERT INTO submission_tokens(submission_id,position,raw_text,normalized) VALUES
 ('82000000-0000-0000-0000-000000000001',0,'Vitamin B3','vitamin b3'),
 ('82000000-0000-0000-0000-000000000001',1,'Unknown','unknown'),
 ('82000000-0000-0000-0000-000000000002',0,'Typo','typo');
UPDATE submission_tokens SET resolution='matched',ingredient_id=(SELECT id FROM improvement_ids WHERE key='titanium') WHERE position=1;
SELECT is(rematch_submission_tokens('82000000-0000-0000-0000-000000000001'),1,'matcher counts exact alias');
SELECT is((SELECT suggestion_source FROM submission_tokens WHERE position=0 AND submission_id='82000000-0000-0000-0000-000000000001'),'alias','matcher records alias source');
SELECT is((SELECT ingredient_id FROM submission_tokens WHERE position=1),(SELECT id FROM improvement_ids WHERE key='titanium'),'matcher preserves resolved token');
SELECT update_submission_token_text((SELECT id FROM submission_tokens WHERE position=1),'Niacinamide');
SELECT ok((SELECT resolution='pending' AND ingredient_id IS NULL AND suggestion_source='exact' AND confidence=1 FROM submission_tokens WHERE position=1),'editing resets curator resolution and matches new text');
SELECT update_submission_token_text((SELECT id FROM submission_tokens WHERE submission_id='82000000-0000-0000-0000-000000000002'),'Vitamin B3');
SELECT is((SELECT suggested_ingredient_id FROM submission_tokens WHERE submission_id='82000000-0000-0000-0000-000000000002'),(SELECT id FROM improvement_ids WHERE key='niacinamide'),'pending submissions can be edited');
SELECT update_submission_token_text((SELECT id FROM submission_tokens WHERE position=1),'Unknown again');
SELECT ok((SELECT suggested_ingredient_id IS NULL AND suggestion_source IS NULL AND confidence IS NULL FROM submission_tokens WHERE position=1),'editing clears stale match');
SELECT is((SELECT submissions_checked FROM rematch_open_submissions()),1,'batch only checks ready submissions');
UPDATE ingredients SET cas_no='curator CAS' WHERE id=(SELECT id FROM improvement_ids WHERE key='colorant');
SELECT apply_cosing_verification((SELECT id FROM improvement_ids WHERE key='colorant'),'{"substanceId":"12345","inciName":"CI 77891","casNo":"API CAS","ecNo":"API EC","functionName":["COLORANT","COLORANT"],"otherNames":["Titanium Dioxide","Other Colorant Name","Other Colorant Name"]}');
SELECT ok((SELECT verified_at IS NOT NULL AND verified_by=auth.uid() AND cas_no='curator CAS' AND ec_no='API EC' AND merged_into_id IS NULL AND inci_name='CI 77891' FROM ingredients WHERE id=(SELECT id FROM improvement_ids WHERE key='colorant')),'CosIng verifies without overwriting curator data or canonical name');
SELECT is((SELECT count(*) FROM ingredient_aliases WHERE ingredient_id=(SELECT id FROM improvement_ids WHERE key='colorant') AND alias_normalized='titanium dioxide'),0::bigint,'CosIng skips canonical name collision');
SELECT is((SELECT count(*) FROM ingredient_aliases WHERE ingredient_id=(SELECT id FROM improvement_ids WHERE key='colorant') AND alias_normalized='other colorant name'),1::bigint,'CosIng deduplicates safe aliases');
SELECT is((SELECT count(*) FROM ingredient_functions WHERE ingredient_id=(SELECT id FROM improvement_ids WHERE key='colorant')),1::bigint,'CosIng deduplicates functions');
SELECT ok(EXISTS(SELECT 1 FROM ingredient_sources s JOIN sources r ON r.id=s.source_id WHERE s.ingredient_id=(SELECT id FROM improvement_ids WHERE key='colorant') AND s.supports='existence' AND r.url='https://ec.europa.eu/growth/tools-databases/cosing/details/12345'),'official existence source attached');
SELECT throws_ok($$SELECT apply_cosing_verification((SELECT id FROM improvement_ids WHERE key='titanium'),'{"substanceId":"12345","inciName":"CI 77891"}')$$,'P0001','exact CosIng name required','CosIng cannot confuse colorant with Titanium Dioxide');
SELECT ok(EXISTS(SELECT 1 FROM audit_log WHERE action='edit_token' AND actor=auth.uid()),'token edits audited');
SELECT ok(EXISTS(SELECT 1 FROM audit_log WHERE action='verify' AND actor=auth.uid()),'CosIng verification audited');
SELECT set_config('request.jwt.claims','{"role":"authenticated","app_metadata":{}}',true);
SELECT throws_ok($$SELECT rematch_open_submissions()$$,'42501','curator authentication required','batch requires curator');
SELECT throws_ok($$SELECT apply_cosing_verification((SELECT id FROM improvement_ids WHERE key='colorant'),'{}')$$,'42501','curator authentication required','CosIng requires curator or worker');
SELECT ok(NOT has_function_privilege('anon','update_submission_token_text(uuid,text)','EXECUTE'),'anonymous token editing revoked');
SELECT ok(NOT has_function_privilege('service_role','rematch_open_submissions()','EXECUTE'),'worker cannot rematch curator queue');
SELECT * FROM finish();
ROLLBACK;
