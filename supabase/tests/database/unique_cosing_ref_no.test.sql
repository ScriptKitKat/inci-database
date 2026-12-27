BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT no_plan();

INSERT INTO auth.users(id,email) VALUES ('91000000-0000-0000-0000-000000000001','unique-cosing-ref@example.test');
SELECT set_config('request.jwt.claims','{"sub":"91000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"glowly_curator":true}}',true);

CREATE TEMP TABLE cosing_ids(key text PRIMARY KEY, id uuid);
INSERT INTO cosing_ids VALUES
  ('existing',create_ingredient('CosIng Existing Ingredient','990001')),
  ('update',create_ingredient('CosIng Update Candidate')),
  ('verify',create_ingredient('CosIng Verify Candidate')),
  ('match',create_ingredient('CosIng Match Candidate')),
  ('trimmed',create_ingredient('CosIng Trimmed Ingredient',' 990002 ')),
  ('verify_trimmed',create_ingredient('CosIng Trimmed Verification')),
  ('match_trimmed',create_ingredient('CosIng Trimmed Match')),
  ('merge_source',create_ingredient('CosIng Merge Source','990005')),
  ('merge_target',create_ingredient('CosIng Merge Target')),
  ('distinct_source',create_ingredient('CosIng Distinct Source','990006')),
  ('distinct_target',create_ingredient('CosIng Distinct Target','990007')),
  ('shared_source',create_ingredient('CosIng Shared Source')),
  ('shared_target',create_ingredient('CosIng Shared Target','990008')),
  ('undo',create_ingredient('CosIng Undo Candidate','990009'));

SELECT lives_ok($$INSERT INTO ingredients(inci_name,cosing_ref_no) VALUES ('CosIng Null One',NULL),('CosIng Null Two',NULL)$$,'multiple NULL references are allowed');
SELECT lives_ok($$INSERT INTO ingredients(inci_name,cosing_ref_no) VALUES ('CosIng Empty',''),('CosIng Whitespace','   ')$$,'empty references are accepted');
SELECT is((SELECT count(*) FROM ingredients WHERE inci_name IN ('CosIng Null One','CosIng Null Two','CosIng Empty','CosIng Whitespace') AND cosing_ref_no IS NULL),4::bigint,'NULL and empty references are stored as NULL');
SELECT is((SELECT cosing_ref_no FROM ingredients WHERE id=(SELECT id FROM cosing_ids WHERE key='trimmed')),'990002','create trims CosIng reference');
SELECT throws_ok($$INSERT INTO ingredients(inci_name,cosing_ref_no) VALUES ('CosIng Direct Duplicate','990001')$$,'23505','CosIng ref 990001 already belongs to "CosIng Existing Ingredient". Merge these ingredients instead.','direct insert has a friendly duplicate error');
SELECT throws_ok($$UPDATE ingredients SET cosing_ref_no=' 990001 ' WHERE id=(SELECT id FROM cosing_ids WHERE key='update')$$,'23505','CosIng ref 990001 already belongs to "CosIng Existing Ingredient". Merge these ingredients instead.','direct update detects trimmed duplicates');
SELECT lives_ok($$UPDATE ingredients SET cosing_ref_no=' 990002 ' WHERE id=(SELECT id FROM cosing_ids WHERE key='trimmed')$$,'direct update keeps its own trimmed reference');
SELECT is((SELECT cosing_ref_no FROM ingredients WHERE id=(SELECT id FROM cosing_ids WHERE key='trimmed')),'990002','direct update stores trimmed reference');
SELECT lives_ok($$UPDATE ingredients SET cosing_ref_no='   ' WHERE inci_name='CosIng Whitespace'$$,'direct whitespace update succeeds');
SELECT is((SELECT cosing_ref_no FROM ingredients WHERE inci_name='CosIng Whitespace'),NULL::text,'direct whitespace update stores NULL');

ALTER TABLE ingredients DISABLE TRIGGER ingredients_normalize_cosing_ref_no;
SELECT throws_ok($$INSERT INTO ingredients(inci_name,cosing_ref_no) VALUES ('CosIng Index Duplicate','990001')$$,'23505',NULL::text,'unique index independently blocks duplicate insert');
SELECT throws_ok($$INSERT INTO ingredients(inci_name,cosing_ref_no) VALUES ('CosIng Index Trimmed Duplicate',' 990001 ')$$,'23505',NULL::text,'unique index independently blocks trimmed duplicate insert');
SELECT throws_ok($$UPDATE ingredients SET cosing_ref_no=' 990001 ' WHERE id=(SELECT id FROM cosing_ids WHERE key='update')$$,'23505',NULL::text,'unique index independently blocks trimmed duplicate update');
ALTER TABLE ingredients ENABLE TRIGGER ingredients_normalize_cosing_ref_no;

SELECT throws_ok($$SELECT create_ingredient('CosIng Create Duplicate',' 990001 ')$$,'23505','CosIng ref 990001 already belongs to "CosIng Existing Ingredient". Merge these ingredients instead.','create names existing reference owner');
SELECT throws_ok($$SELECT update_ingredient((SELECT id FROM cosing_ids WHERE key='update'),'CosIng Update Candidate',' 990001 ')$$,'23505','CosIng ref 990001 already belongs to "CosIng Existing Ingredient". Merge these ingredients instead.','update names existing reference owner');
SELECT throws_ok($$SELECT verify_ingredient((SELECT id FROM cosing_ids WHERE key='verify'),'https://example.test/cosing-duplicate',NULL,' 990001 ')$$,'23505','CosIng ref 990001 already belongs to "CosIng Existing Ingredient". Merge these ingredients instead.','verify names existing reference owner');
SELECT throws_ok($$SELECT apply_cosing_verification((SELECT id FROM cosing_ids WHERE key='match'),'{"substanceId":"990001","inciName":"CosIng Match Candidate"}')$$,'23505','CosIng ref 990001 already belongs to "CosIng Existing Ingredient". Merge these ingredients instead.','CosIng match names existing reference owner');
SELECT ok((SELECT verified_at IS NULL AND cosing_ref_no IS NULL FROM ingredients WHERE id=(SELECT id FROM cosing_ids WHERE key='verify')),'failed verification leaves ingredient unchanged');
SELECT ok(NOT EXISTS(SELECT 1 FROM ingredient_sources WHERE ingredient_id=(SELECT id FROM cosing_ids WHERE key='match')),'failed CosIng match leaves no evidence links');
SELECT lives_ok($$SELECT update_ingredient((SELECT id FROM cosing_ids WHERE key='existing'),'CosIng Existing Ingredient',' 990001 ')$$,'update accepts its own unchanged reference');
SELECT lives_ok($$SELECT verify_ingredient((SELECT id FROM cosing_ids WHERE key='existing'),'https://example.test/cosing-existing',NULL,' 990001 ')$$,'verify accepts its own unchanged reference');
SELECT lives_ok($$SELECT verify_ingredient((SELECT id FROM cosing_ids WHERE key='existing'),'https://example.test/cosing-existing')$$,'reverification retains existing reference when omitted');
SELECT is((SELECT cosing_ref_no FROM ingredients WHERE id=(SELECT id FROM cosing_ids WHERE key='existing')),'990001','reverification preserves trimmed identity');
SELECT lives_ok($$SELECT apply_cosing_verification((SELECT id FROM cosing_ids WHERE key='existing'),'{"substanceId":"990001","inciName":"CosIng Existing Ingredient"}')$$,'CosIng match accepts its own unchanged reference');
SELECT lives_ok($$SELECT apply_cosing_verification((SELECT id FROM cosing_ids WHERE key='existing'),'{"substanceId":"990001","inciName":"CosIng Existing Ingredient"}')$$,'CosIng match can reverify the same reference');

INSERT INTO cosing_ids VALUES ('empty_create',create_ingredient('CosIng Empty Create','   '));
SELECT is((SELECT cosing_ref_no FROM ingredients WHERE id=(SELECT id FROM cosing_ids WHERE key='empty_create')),NULL::text,'create stores whitespace as NULL');
SELECT update_ingredient((SELECT id FROM cosing_ids WHERE key='trimmed'),'CosIng Trimmed Ingredient','   ');
SELECT is((SELECT cosing_ref_no FROM ingredients WHERE id=(SELECT id FROM cosing_ids WHERE key='trimmed')),NULL::text,'update stores whitespace as NULL');
SELECT verify_ingredient((SELECT id FROM cosing_ids WHERE key='verify_trimmed'),'https://example.test/cosing-trimmed',NULL,' 990003 ');
SELECT is((SELECT cosing_ref_no FROM ingredients WHERE id=(SELECT id FROM cosing_ids WHERE key='verify_trimmed')),'990003','verify stores trimmed reference');
SELECT verify_ingredient((SELECT id FROM cosing_ids WHERE key='verify_trimmed'),'https://example.test/cosing-trimmed',NULL,'   ');
SELECT is((SELECT cosing_ref_no FROM ingredients WHERE id=(SELECT id FROM cosing_ids WHERE key='verify_trimmed')),NULL::text,'verify stores whitespace as NULL');
SELECT apply_cosing_verification((SELECT id FROM cosing_ids WHERE key='match_trimmed'),'{"substanceId":" 990004 ","inciName":"CosIng Trimmed Match"}');
SELECT is((SELECT cosing_ref_no FROM ingredients WHERE id=(SELECT id FROM cosing_ids WHERE key='match_trimmed')),'990004','CosIng match stores trimmed reference');

SELECT set_config('request.jwt.claims','{"role":"service_role"}',true);
SELECT lives_ok($$SELECT verify_ingredient((SELECT id FROM cosing_ids WHERE key='match_trimmed'),'https://ec.europa.eu/growth/tools-databases/cosing/details/990004','CosIng Trimmed Match',' 990004 ',true)$$,'automatic verification accepts trimmed reference and official evidence');
SELECT throws_ok($$SELECT verify_ingredient((SELECT id FROM cosing_ids WHERE key='verify'),'https://ec.europa.eu/growth/tools-databases/cosing/details/990001','CosIng Verify Candidate','990001',true)$$,'23505','CosIng ref 990001 already belongs to "CosIng Existing Ingredient". Merge these ingredients instead.','automatic verification names existing reference owner');
SELECT set_config('request.jwt.claims','{"sub":"91000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"glowly_curator":true}}',true);

SELECT lives_ok($$SELECT merge_ingredient((SELECT id FROM cosing_ids WHERE key='merge_source'),(SELECT id FROM cosing_ids WHERE key='merge_target'),'Preserve CosIng identity')$$,'merge transfers a reference to an empty target');
SELECT is((SELECT cosing_ref_no FROM ingredients WHERE id=(SELECT id FROM cosing_ids WHERE key='merge_target')),'990005','merge target inherits source reference');
SELECT ok((SELECT cosing_ref_no IS NULL AND merged_into_id=(SELECT id FROM cosing_ids WHERE key='merge_target') FROM ingredients WHERE id=(SELECT id FROM cosing_ids WHERE key='merge_source')),'merge clears transferred source reference and retains source row');
SELECT lives_ok($$SELECT merge_ingredient((SELECT id FROM cosing_ids WHERE key='distinct_source'),(SELECT id FROM cosing_ids WHERE key='distinct_target'),'Preserve distinct references')$$,'merge accepts different nonempty references');
SELECT is((SELECT cosing_ref_no FROM ingredients WHERE id=(SELECT id FROM cosing_ids WHERE key='distinct_source')),'990006','different source reference remains on merged row');
SELECT is((SELECT cosing_ref_no FROM ingredients WHERE id=(SELECT id FROM cosing_ids WHERE key='distinct_target')),'990007','different target reference remains unchanged');
INSERT INTO cosing_ids VALUES ('reassigned',create_ingredient('CosIng Reassigned Ingredient','990006'));
SELECT is((SELECT cosing_ref_no FROM ingredients WHERE id=(SELECT id FROM cosing_ids WHERE key='reassigned')),'990006','merged rows do not prevent assigning their reference to an active ingredient');
SELECT throws_ok($$UPDATE ingredients SET merged_into_id=NULL WHERE id=(SELECT id FROM cosing_ids WHERE key='distinct_source')$$,'23505','CosIng ref 990006 already belongs to "CosIng Reassigned Ingredient". Merge these ingredients instead.','reactivating a merged row cannot violate active uniqueness');
SELECT throws_ok($$SELECT undo_audit_log_entry((SELECT id FROM audit_log WHERE entity_id=(SELECT id FROM cosing_ids WHERE key='distinct_source') AND action='merge'))$$,'P0001','action merge is not auto-reversible','merge cannot be undone through audit restore');

DROP INDEX ingredients_cosing_ref_no_unique;
ALTER TABLE ingredients DISABLE TRIGGER ingredients_normalize_cosing_ref_no;
UPDATE ingredients SET cosing_ref_no='990008' WHERE id=(SELECT id FROM cosing_ids WHERE key='shared_source');
ALTER TABLE ingredients ENABLE TRIGGER ingredients_normalize_cosing_ref_no;
SELECT lives_ok($$SELECT merge_ingredient((SELECT id FROM cosing_ids WHERE key='shared_source'),(SELECT id FROM cosing_ids WHERE key='shared_target'),'Repair legacy duplicate reference')$$,'merge repairs legacy active ingredients sharing a reference');
CREATE UNIQUE INDEX ingredients_cosing_ref_no_unique ON ingredients (btrim(cosing_ref_no))
WHERE nullif(btrim(cosing_ref_no), '') IS NOT NULL AND merged_into_id IS NULL;
SELECT is((SELECT count(*) FROM ingredients WHERE cosing_ref_no='990008' AND merged_into_id IS NULL),1::bigint,'shared reference has exactly one active owner after merge');
SELECT ok((SELECT merged_into_id=(SELECT id FROM cosing_ids WHERE key='shared_target') AND cosing_ref_no='990008' FROM ingredients WHERE id=(SELECT id FROM cosing_ids WHERE key='shared_source')),'shared reference remains on historical source row');
SELECT throws_ok($$UPDATE ingredients SET merged_into_id=NULL WHERE id=(SELECT id FROM cosing_ids WHERE key='shared_source')$$,'23505','CosIng ref 990008 already belongs to "CosIng Shared Target". Merge these ingredients instead.','unmerging a shared reference is blocked');
SELECT throws_ok($$INSERT INTO ingredients(inci_name,cosing_ref_no) VALUES ('CosIng Shared Duplicate',' 990008 ')$$,'23505','CosIng ref 990008 already belongs to "CosIng Shared Target". Merge these ingredients instead.','shared reference remains protected after merge');

SELECT update_ingredient((SELECT id FROM cosing_ids WHERE key='undo'),'CosIng Undo Candidate',NULL);
INSERT INTO cosing_ids VALUES ('undo_owner',create_ingredient('CosIng Undo Reference Owner','990009'));
SELECT throws_ok($$SELECT undo_audit_log_entry((SELECT id FROM audit_log WHERE entity_id=(SELECT id FROM cosing_ids WHERE key='undo') AND action='update'))$$,'23505','CosIng ref 990009 already belongs to "CosIng Undo Reference Owner". Merge these ingredients instead.','undo restores receive the friendly duplicate error');
SELECT is((SELECT cosing_ref_no FROM ingredients WHERE id=(SELECT id FROM cosing_ids WHERE key='undo')),NULL::text,'failed undo leaves original row unchanged');
SELECT ok(has_function_privilege('service_role','verify_ingredient(uuid,text,text,text,boolean)','EXECUTE'),'automatic verification grant preserved');
SELECT ok(has_function_privilege('service_role','apply_cosing_verification(uuid,jsonb)','EXECUTE'),'CosIng match worker grant preserved');
SELECT ok(NOT has_function_privilege('authenticated','glowly_check_cosing_ref_no(uuid,text)','EXECUTE'),'internal reference check is not exposed as an RPC');
SELECT * FROM finish();
ROLLBACK;
