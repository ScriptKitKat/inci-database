BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT no_plan();
INSERT INTO auth.users(id,email) VALUES ('31000000-0000-0000-0000-000000000001','workspace@example.test');
CREATE TEMP TABLE workspace_ids (key text PRIMARY KEY, id uuid);
SELECT set_config('request.jwt.claims','{"sub":"31000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"glowly_curator":true}}',true);
INSERT INTO workspace_ids VALUES ('brand', create_brand(' Workspace ', 'https://example.test'));
SELECT is(create_brand('workspace'), (SELECT id FROM workspace_ids WHERE key='brand'), 'brand reuses case insensitive match');
SELECT update_brand((SELECT id FROM workspace_ids WHERE key='brand'), 'Workspace edited', 'https://example.test/brand');
INSERT INTO workspace_ids VALUES ('ingredient', create_ingredient('Workspace Water'));
SELECT throws_ok($$SELECT create_ingredient('workspace water')$$,'23505','Ingredient "workspace water" already exists','case insensitive ingredient duplicate rejected');
SELECT update_ingredient((SELECT id FROM workspace_ids WHERE key='ingredient'), 'Workspace Aqua','1');
INSERT INTO workspace_ids VALUES ('alias', add_ingredient_alias((SELECT id FROM workspace_ids WHERE key='ingredient'),'Workspace water'));
INSERT INTO workspace_ids VALUES ('product',create_product_manual((SELECT id FROM workspace_ids WHERE key='brand'), 'Manual cream', '12345', '[{"position":0,"raw_text":"Workspace water"},{"position":1,"raw_text":"Unknown"}]'));
SELECT ok((SELECT submission_id IS NULL AND version=1 AND is_current AND approved_by=auth.uid() AND approved_at IS NOT NULL FROM product_formulas WHERE product_id=(SELECT id FROM workspace_ids WHERE key='product')),'manual formula records curator with null submission');
SELECT is((SELECT ingredient_id FROM product_ingredients WHERE position=0), (SELECT id FROM workspace_ids WHERE key='ingredient'),'manual formula links alias');
SELECT is((SELECT ingredient_id FROM product_ingredients WHERE position=1),NULL::uuid,'unknown item stays unmatched');
SELECT throws_ok($$SELECT create_product_manual((SELECT id FROM workspace_ids WHERE key='brand'),'Empty',NULL,'[]')$$,'P0001','at least one formula item required','empty manual formula rejected');
SELECT update_product((SELECT id FROM workspace_ids WHERE key='product'),(SELECT id FROM workspace_ids WHERE key='brand'),'Edited cream','54321');
SELECT update_formula_ingredients((SELECT id FROM product_formulas WHERE product_id=(SELECT id FROM workspace_ids WHERE key='product')), jsonb_build_array(jsonb_build_object('position',0,'raw_text','Unlinked water','is_optional',true)));
SELECT ok((SELECT ingredient_id IS NULL AND is_optional FROM product_ingredients LIMIT 1),'formula explicitly unlinks and toggles optional');
SELECT verify_ingredient((SELECT id FROM workspace_ids WHERE key='ingredient'),'https://example.test/existence');
SELECT upsert_ingredient_profile((SELECT id FROM workspace_ids WHERE key='ingredient'),'goodie','A summary','https://example.test/profile');
SELECT throws_ok($$SELECT unverify_ingredient((SELECT id FROM workspace_ids WHERE key='ingredient'),'correction')$$,'P0001','remove the profile before unverifying','profile protects verification');
SELECT throws_ok($$SELECT remove_ingredient_source((SELECT id FROM workspace_ids WHERE key='ingredient'),(SELECT id FROM sources WHERE url='https://example.test/existence'),'existence')$$,'23514','verified ingredient requires existence evidence','last evidence protected');
INSERT INTO workspace_ids VALUES ('tag',upsert_tag('benefit','Hydrating'));
INSERT INTO workspace_ids VALUES ('function',upsert_function('workspace_humectant','Humectant','Water binding'));
SELECT set_ingredient_tags((SELECT id FROM workspace_ids WHERE key='ingredient'),ARRAY[(SELECT id FROM workspace_ids WHERE key='tag')],'https://example.test/tags');
SELECT set_ingredient_functions((SELECT id FROM workspace_ids WHERE key='ingredient'),ARRAY[(SELECT id FROM workspace_ids WHERE key='function')],'https://example.test/functions');
SELECT throws_ok($$SELECT set_ingredient_tags((SELECT id FROM workspace_ids WHERE key='ingredient'),ARRAY['99999999-0000-0000-0000-000000000000'::uuid],'https://example.test/tags')$$,'P0001','controlled tags required','invented tags rejected');
SELECT throws_ok($$SELECT set_ingredient_functions((SELECT id FROM workspace_ids WHERE key='ingredient'),ARRAY['99999999-0000-0000-0000-000000000000'::uuid],'https://example.test/functions')$$,'P0001','controlled functions required','invented functions rejected');
SELECT rename_tag((SELECT id FROM workspace_ids WHERE key='tag'),'Moisturizing');
SELECT rename_function((SELECT id FROM workspace_ids WHERE key='function'),'Water binding');
SELECT is((SELECT count(*) FROM ingredient_tags WHERE tag_id=(SELECT id FROM workspace_ids WHERE key='tag')),1::bigint,'tag rename retains assignment');
SELECT is((SELECT count(*) FROM ingredient_functions WHERE function_id=(SELECT id FROM workspace_ids WHERE key='function')),1::bigint,'function rename retains assignment');
INSERT INTO workspace_ids VALUES ('note',upsert_ingredient_note(NULL,(SELECT id FROM workspace_ids WHERE key='ingredient'),'quick_fact','Fact',0,'https://example.test/note'));
SELECT upsert_ingredient_note((SELECT id FROM workspace_ids WHERE key='note'),(SELECT id FROM workspace_ids WHERE key='ingredient'),'usage_tip','Tip',1,'https://example.test/note');
INSERT INTO workspace_ids VALUES ('warning',upsert_ingredient_warning(NULL,(SELECT id FROM workspace_ids WHERE key='ingredient'),'sun_sensitivity','am','info','Message','https://example.test/warning'));
SELECT upsert_ingredient_warning((SELECT id FROM workspace_ids WHERE key='warning'),(SELECT id FROM workspace_ids WHERE key='ingredient'),'sun_sensitivity','pm','caution','Edited','https://example.test/warning');
INSERT INTO workspace_ids VALUES ('regulation',upsert_ingredient_regulation(NULL,(SELECT id FROM workspace_ids WHERE key='ingredient'),'EU','restricted','III','1%','Conditions','https://example.test/regulation','2026-12-21'));
SELECT upsert_ingredient_regulation((SELECT id FROM workspace_ids WHERE key='regulation'),(SELECT id FROM workspace_ids WHERE key='ingredient'),'EU','allowed',NULL,NULL,NULL,'https://example.test/regulation','2026-12-21');
INSERT INTO workspace_ids VALUES ('source',add_ingredient_source((SELECT id FROM workspace_ids WHERE key='ingredient'),'https://example.test/extra','Extra','function'));
SELECT remove_ingredient_source((SELECT id FROM workspace_ids WHERE key='ingredient'),(SELECT id FROM workspace_ids WHERE key='source'),'function');
SELECT delete_ingredient_note((SELECT id FROM workspace_ids WHERE key='note'));
SELECT delete_ingredient_warning((SELECT id FROM workspace_ids WHERE key='warning'));
SELECT delete_ingredient_regulation((SELECT id FROM workspace_ids WHERE key='regulation'));
SELECT remove_ingredient_alias((SELECT id FROM workspace_ids WHERE key='alias'));
SELECT delete_ingredient_profile((SELECT id FROM workspace_ids WHERE key='ingredient'));
SELECT unverify_ingredient((SELECT id FROM workspace_ids WHERE key='ingredient'),'Recheck evidence');
SELECT ok((SELECT verified_at IS NULL FROM ingredients WHERE id=(SELECT id FROM workspace_ids WHERE key='ingredient')),'unverify after profile deletion');
INSERT INTO submissions(id,brand_name,product_name,raw_ingredient_text,fingerprint,status) VALUES
 ('32000000-0000-0000-0000-000000000001','Submitted brand','Existing brand product','Water','workspace-one','ready'),
 ('32000000-0000-0000-0000-000000000002','Submitted brand','New brand product','Water','workspace-two','ready'),
 ('32000000-0000-0000-0000-000000000003','Submitted brand','Failed product','Water','workspace-three','pending');
INSERT INTO submission_tokens(submission_id,position,raw_text,normalized) SELECT id,0,'Water','water' FROM submissions WHERE fingerprint LIKE 'workspace-%' AND status='ready';
SELECT approve_submission('32000000-0000-0000-0000-000000000001',jsonb_build_array(jsonb_build_object('position',0,'resolution','matched','ingredient_id',(SELECT id FROM workspace_ids WHERE key='ingredient'))),p_brand_id => (SELECT id FROM workspace_ids WHERE key='brand'));
SELECT throws_ok($$SELECT approve_submission('32000000-0000-0000-0000-000000000002','[]',(SELECT id FROM workspace_ids WHERE key='brand'),p_brand_name => 'Both')$$,'P0001','choose brand id or brand name, not both','brand choices mutually exclusive');
SELECT approve_submission('32000000-0000-0000-0000-000000000002',jsonb_build_array(jsonb_build_object('position',0,'resolution','matched','ingredient_id',(SELECT id FROM workspace_ids WHERE key='ingredient'))),p_brand_name => 'Curator chosen brand',p_product_name => 'Edited approval name',p_barcode => 'WORKSPACE-APPROVED');
SELECT is((SELECT name FROM products WHERE barcode='WORKSPACE-APPROVED'),'Edited approval name','approval saves edited name and barcode atomically');
SELECT is((SELECT b.name FROM submissions s JOIN products p ON p.id=s.product_id JOIN brands b ON b.id=p.brand_id WHERE s.id='32000000-0000-0000-0000-000000000002'),'Curator chosen brand','inline brand differs from submitted brand');
INSERT INTO submission_jobs(submission_id,attempts,last_error,locked_at) VALUES ('32000000-0000-0000-0000-000000000003',3,'Failed',now());
SELECT retry_submission_job('32000000-0000-0000-0000-000000000003');
SELECT ok((SELECT attempts=0 AND last_error IS NULL AND locked_at IS NULL FROM submission_jobs WHERE submission_id='32000000-0000-0000-0000-000000000003'),'retry resets failed pending job');
SELECT throws_ok($$SELECT retry_submission_job('32000000-0000-0000-0000-000000000003')$$,'P0002',NULL,'healthy pending job cannot be retried');
UPDATE submission_jobs SET attempts=3 WHERE submission_id='32000000-0000-0000-0000-000000000003';
SELECT retry_submission_job('32000000-0000-0000-0000-000000000003');
UPDATE submissions SET status='rejected' WHERE id='32000000-0000-0000-0000-000000000003';
SELECT throws_ok($$SELECT retry_submission_job('32000000-0000-0000-0000-000000000003')$$,'P0001','only pending submissions can be retried','reviewed submission cannot be retried');
SELECT ok(EXISTS (SELECT 1 FROM audit_log WHERE actor=auth.uid() AND action=expected.action), 'audit: ' || expected.action)
FROM unnest(ARRAY['create','update','create_manual','edit_formula','add_alias','remove_alias','upsert_profile','delete_profile','unverify','set_functions','set_tags','upsert_note','delete_note','upsert_warning','delete_warning','upsert_regulation','delete_regulation','add_source','remove_source','upsert','rename','retry_job','approve']) expected(action);
SELECT ok(to_regprocedure('approve_submission(uuid,jsonb,uuid,uuid,text)') IS NULL,'old approval signature removed');
SELECT verify_ingredient((SELECT id FROM workspace_ids WHERE key='ingredient'),'https://example.test/existence');
SELECT update_ingredient((SELECT id FROM workspace_ids WHERE key='ingredient'), 'Workspace Aqua', '1', ' 7732-18-5 ', ' 231-791-2 ');
SELECT is((SELECT cas_no FROM ingredients WHERE id=(SELECT id FROM workspace_ids WHERE key='ingredient')), '7732-18-5', 'CAS is trimmed');
SELECT is((SELECT ec_no FROM ingredients WHERE id=(SELECT id FROM workspace_ids WHERE key='ingredient')), '231-791-2', 'EC is trimmed');
SELECT upsert_ingredient_profile((SELECT id FROM workspace_ids WHERE key='ingredient'),'neutral','Source optional');
SELECT ok((SELECT source_id IS NULL FROM ingredient_profiles WHERE ingredient_id=(SELECT id FROM workspace_ids WHERE key='ingredient')),'profile source optional');
SELECT set_ingredient_functions((SELECT id FROM workspace_ids WHERE key='ingredient'),ARRAY[(SELECT id FROM workspace_ids WHERE key='function')]);
SELECT ok((SELECT source_id IS NULL FROM ingredient_functions WHERE ingredient_id=(SELECT id FROM workspace_ids WHERE key='ingredient')),'function source optional');
SELECT upsert_tag('origin','Plant');
SELECT upsert_tag('flag','May clog pores for some people');
INSERT INTO workspace_ids VALUES ('optional_note',upsert_ingredient_note(NULL,(SELECT id FROM workspace_ids WHERE key='ingredient'),'how_it_works','Binds water',0));
INSERT INTO workspace_ids VALUES ('optional_warning',upsert_ingredient_warning(NULL,(SELECT id FROM workspace_ids WHERE key='ingredient'),'irritation','','caution','Can irritate at high strength'));
SELECT ok((SELECT scope IS NULL AND source_id IS NULL FROM ingredient_warnings WHERE id=(SELECT id FROM workspace_ids WHERE key='optional_warning')),'warning scope and source optional');
INSERT INTO workspace_ids VALUES ('optional_regulation',upsert_ingredient_regulation(NULL,(SELECT id FROM workspace_ids WHERE key='ingredient'),'EU','not_listed',NULL,NULL,NULL));
SELECT ok((SELECT source_id IS NULL FROM ingredient_regulations WHERE id=(SELECT id FROM workspace_ids WHERE key='optional_regulation')),'regulation source optional');
INSERT INTO workspace_ids VALUES ('other',create_ingredient('Pairing Other')),('merged',create_ingredient('Pairing Merged')),('third',create_ingredient('Pairing Third'));
SELECT verify_ingredient((SELECT id FROM workspace_ids WHERE key='other'),'https://example.test/other');
INSERT INTO workspace_ids VALUES ('pair',upsert_ingredient_interaction((SELECT id FROM workspace_ids WHERE key='other'),(SELECT id FROM workspace_ids WHERE key='ingredient'),'caution','Conditionally useful'));
SELECT ok((SELECT ingredient_a_id < ingredient_b_id AND source_id IS NULL FROM ingredient_interactions WHERE id=(SELECT id FROM workspace_ids WHERE key='pair')),'pair canonical and optional source');
SELECT is(upsert_ingredient_interaction((SELECT id FROM workspace_ids WHERE key='ingredient'),(SELECT id FROM workspace_ids WHERE key='other'),'works_well','Useful together'),(SELECT id FROM workspace_ids WHERE key='pair'),'reverse pair updates same row');
SELECT throws_ok($$SELECT upsert_ingredient_interaction((SELECT id FROM workspace_ids WHERE key='ingredient'),(SELECT id FROM workspace_ids WHERE key='ingredient'),'avoid','Self')$$,'P0001','distinct ingredients required','self pairing rejected');
SELECT upsert_ingredient_interaction((SELECT id FROM workspace_ids WHERE key='merged'),(SELECT id FROM workspace_ids WHERE key='ingredient'),'avoid','Self after merge');
SELECT upsert_ingredient_interaction((SELECT id FROM workspace_ids WHERE key='merged'),(SELECT id FROM workspace_ids WHERE key='other'),'avoid','Duplicate after merge');
SELECT upsert_ingredient_interaction((SELECT id FROM workspace_ids WHERE key='merged'),(SELECT id FROM workspace_ids WHERE key='third'),'caution','Repoint');
SELECT merge_ingredient((SELECT id FROM workspace_ids WHERE key='merged'),(SELECT id FROM workspace_ids WHERE key='ingredient'),'Canonicalize');
SELECT is((SELECT count(*) FROM ingredient_interactions WHERE (SELECT id FROM workspace_ids WHERE key='merged') IN (ingredient_a_id,ingredient_b_id)),0::bigint,'merge removes all source references');
SELECT is((SELECT count(*) FROM ingredient_interactions WHERE (SELECT id FROM workspace_ids WHERE key='ingredient') IN (ingredient_a_id,ingredient_b_id)),2::bigint,'merge removes self and duplicate and retains other pairing');
SELECT delete_ingredient_interaction((SELECT id FROM workspace_ids WHERE key='pair'));
SELECT ok(NOT EXISTS(SELECT 1 FROM ingredient_interactions WHERE id=(SELECT id FROM workspace_ids WHERE key='pair')),'pair delete');
INSERT INTO submissions(id,brand_name,product_name,raw_ingredient_text,fingerprint,status) VALUES ('32000000-0000-0000-0000-000000000004','Tokens','Gaps','Water','workspace-gaps','ready');
SELECT is(add_submission_token('32000000-0000-0000-0000-000000000004','Water',(SELECT id FROM workspace_ids WHERE key='ingredient')),0,'first token position');
SELECT is(add_submission_token('32000000-0000-0000-0000-000000000004','Discard'),1,'second token position');
SELECT delete_submission_token('32000000-0000-0000-0000-000000000004',0);
SELECT is(add_submission_token('32000000-0000-0000-0000-000000000004','Water',(SELECT id FROM workspace_ids WHERE key='ingredient')),2,'append preserves gap');
SELECT approve_submission('32000000-0000-0000-0000-000000000004',jsonb_build_array(jsonb_build_object('position',1,'resolution','junk'),jsonb_build_object('position',2,'resolution','matched','ingredient_id',(SELECT id FROM workspace_ids WHERE key='ingredient'))));
SELECT ok((SELECT status='approved' FROM submissions WHERE fingerprint='workspace-gaps'),'approve accepts token gaps');
INSERT INTO workspace_ids VALUES ('draft',create_ingredient_draft((SELECT id FROM workspace_ids WHERE key='ingredient'),jsonb_build_array(
 jsonb_build_object('kind','identity','cas_no','Updated CAS','ec_no','Updated EC'),
 jsonb_build_object('kind','alias','alias','Draft alias'),
 jsonb_build_object('kind','profile','rating','goodie','summary','Draft profile'),
 jsonb_build_object('kind','function','code','workspace_humectant','label','Water binding'),
 jsonb_build_object('kind','tag','type','origin','label','Synthetic'),
 jsonb_build_object('kind','tag','type','flag','label','Conditional flag'),
 jsonb_build_object('kind','note','note_kind','usage_tip','body','Use as tolerated'),
 jsonb_build_object('kind','warning','warning_kind','sun_sensitivity','severity','info','message','Use sun protection when appropriate'),
 jsonb_build_object('kind','regulation','authority','EU','status','not_listed','checked_at','2026-12-21'),
 jsonb_build_object('kind','interaction','other_ingredient_id',(SELECT id FROM workspace_ids WHERE key='other'),'interaction_kind','works_well','message','May work well together')
)));
SELECT publish_ingredient_draft((SELECT id FROM workspace_ids WHERE key='draft'));
SELECT is((SELECT cas_no FROM ingredients WHERE id=(SELECT id FROM workspace_ids WHERE key='ingredient')),'Updated CAS','draft identity published');
SELECT ok(EXISTS(SELECT 1 FROM ingredient_aliases WHERE alias='Draft alias'),'draft alias published');
SELECT ok(EXISTS(SELECT 1 FROM ingredient_profiles WHERE ingredient_id=(SELECT id FROM workspace_ids WHERE key='ingredient') AND summary='Draft profile' AND source_id IS NULL),'draft profile without source');
SELECT ok(EXISTS(SELECT 1 FROM ingredient_notes WHERE ingredient_id=(SELECT id FROM workspace_ids WHERE key='ingredient') AND body='Use as tolerated' AND source_id IS NULL),'draft note without source');
SELECT ok(EXISTS(SELECT 1 FROM ingredient_warnings WHERE ingredient_id=(SELECT id FROM workspace_ids WHERE key='ingredient') AND kind='sun_sensitivity' AND scope IS NULL),'draft warning without scope');
SELECT ok(EXISTS(SELECT 1 FROM ingredient_interactions WHERE kind='works_well' AND message='May work well together'),'draft interaction published');
INSERT INTO workspace_ids VALUES ('undo_note',upsert_ingredient_note(NULL,(SELECT id FROM workspace_ids WHERE key='ingredient'),'quick_fact','Undo insert',0));
INSERT INTO workspace_ids SELECT 'insert_audit',id FROM audit_log WHERE entity_id=(SELECT id FROM workspace_ids WHERE key='undo_note') AND action='upsert_note';
SELECT undo_audit_log_entry((SELECT id FROM workspace_ids WHERE key='insert_audit'));
SELECT ok(NOT EXISTS(SELECT 1 FROM ingredient_notes WHERE id=(SELECT id FROM workspace_ids WHERE key='undo_note')),'undo insert deletes row');
SELECT throws_ok($$SELECT undo_audit_log_entry((SELECT id FROM workspace_ids WHERE key='insert_audit'))$$,'P0001','audit entry already undone','double undo blocked');
SELECT upsert_ingredient_note((SELECT id FROM workspace_ids WHERE key='optional_note'),(SELECT id FROM workspace_ids WHERE key='ingredient'),'quick_fact','Changed',0);
SELECT undo_audit_log_entry((SELECT id FROM audit_log WHERE entity_id=(SELECT id FROM workspace_ids WHERE key='optional_note') AND action='upsert_note' AND "before" IS NOT NULL));
SELECT is((SELECT body FROM ingredient_notes WHERE id=(SELECT id FROM workspace_ids WHERE key='optional_note')),'Binds water','undo update restores before');
SELECT delete_ingredient_note((SELECT id FROM workspace_ids WHERE key='optional_note'));
SELECT undo_audit_log_entry((SELECT id FROM audit_log WHERE entity_id=(SELECT id FROM workspace_ids WHERE key='optional_note') AND action='delete_note'));
SELECT is((SELECT body FROM ingredient_notes WHERE id=(SELECT id FROM workspace_ids WHERE key='optional_note')),'Binds water','undo delete restores row');
SELECT throws_ok($$SELECT undo_audit_log_entry((SELECT id FROM audit_log WHERE action='publish_draft' LIMIT 1))$$,'P0001','action publish_draft is not auto-reversible','multi-table undo blocked');
INSERT INTO submissions(id,brand_name,product_name,raw_ingredient_text,fingerprint,status) VALUES
 ('32000000-0000-0000-0000-000000000005','Dup brand','Dup product','Water','workspace-dup','ready'),
 ('32000000-0000-0000-0000-000000000006','Dup brand','Dup pair product','Water','workspace-dup-pair','ready'),
 ('32000000-0000-0000-0000-000000000007','Percent brand','Percent product','Zinc Oxide 12%','workspace-percent','ready');
INSERT INTO submission_tokens(submission_id,position,raw_text,normalized) VALUES
 ('32000000-0000-0000-0000-000000000005',0,'Water','water'),
 ('32000000-0000-0000-0000-000000000005',2,'workspace aqua','workspace aqua'),
 ('32000000-0000-0000-0000-000000000006',0,'Dup Pair One','dup pair one'),
 ('32000000-0000-0000-0000-000000000006',1,'dup pair one','dup pair one'),
 ('32000000-0000-0000-0000-000000000007',0,'Zinc Oxide 12%','zinc oxide 12'),
 ('32000000-0000-0000-0000-000000000007',1,'Zinc white','zinc white');
INSERT INTO workspace_ids VALUES ('zinc', create_ingredient('Zinc Oxide'));
SELECT throws_ok($$SELECT approve_submission('32000000-0000-0000-0000-000000000005',jsonb_build_array(jsonb_build_object('position',0,'resolution','matched','ingredient_id',(SELECT id FROM workspace_ids WHERE key='ingredient')),jsonb_build_object('position',2,'resolution','new')))$$,'23505','Ingredient "workspace aqua" (token #2) already exists; match it instead of marking New','new token duplicating existing ingredient names ingredient and token number');
SELECT ok((SELECT status='ready' FROM submissions WHERE id='32000000-0000-0000-0000-000000000005'),'duplicate new token leaves submission ready');
SELECT throws_ok($$SELECT approve_submission('32000000-0000-0000-0000-000000000006',jsonb_build_array(jsonb_build_object('position',1,'resolution','new'),jsonb_build_object('position',0,'resolution','new','inci_name','Dup Pair One')))$$,'23505','Ingredient "dup pair one" (token #2) already exists; match it instead of marking New','second new token duplicating earlier new token names ingredient and token number');
SELECT ok(NOT EXISTS(SELECT 1 FROM ingredients WHERE lower(inci_name)='dup pair one'),'duplicate new tokens roll back created ingredient');
SELECT approve_submission('32000000-0000-0000-0000-000000000007',jsonb_build_array(jsonb_build_object('position',0,'resolution','matched','ingredient_id',(SELECT id FROM workspace_ids WHERE key='zinc')),jsonb_build_object('position',1,'resolution','matched','ingredient_id',(SELECT id FROM workspace_ids WHERE key='zinc'))));
SELECT ok((SELECT status='approved' FROM submissions WHERE id='32000000-0000-0000-0000-000000000007'),'approval with percentage token succeeds');
SELECT ok(NOT EXISTS(SELECT 1 FROM ingredient_aliases WHERE alias='Zinc Oxide 12%'),'percentage raw text not saved as alias');
SELECT ok(EXISTS(SELECT 1 FROM ingredient_aliases WHERE ingredient_id=(SELECT id FROM workspace_ids WHERE key='zinc') AND alias='Zinc white'),'non-percentage raw text still saved as alias');
SELECT throws_ok($$SELECT update_ingredient((SELECT id FROM workspace_ids WHERE key='zinc'),'WORKSPACE AQUA')$$,'23505','Ingredient "WORKSPACE AQUA" already exists','update_ingredient duplicate error names ingredient');
SELECT set_config('request.jwt.claims','{"sub":"31000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{}}',true);
SELECT throws_ok($$SELECT create_brand(NULL::text, NULL::text)$$,'42501','curator authentication required','create_brand rejects non-curators');
SELECT throws_ok($$SELECT update_brand(NULL::uuid, NULL::text, NULL::text)$$,'42501','curator authentication required','update_brand rejects non-curators');
SELECT throws_ok($$SELECT create_product_manual(NULL::uuid, NULL::text, NULL::text, NULL::jsonb)$$,'42501','curator authentication required','create_product_manual rejects non-curators');
SELECT throws_ok($$SELECT update_product(NULL::uuid, NULL::uuid, NULL::text, NULL::text)$$,'42501','curator authentication required','update_product rejects non-curators');
SELECT throws_ok($$SELECT update_formula_ingredients(NULL::uuid, NULL::jsonb)$$,'42501','curator authentication required','update_formula_ingredients rejects non-curators');
SELECT throws_ok($$SELECT create_ingredient(NULL::text, NULL::text)$$,'42501','curator authentication required','create_ingredient rejects non-curators');
SELECT throws_ok($$SELECT update_ingredient(NULL::uuid, NULL::text, NULL::text)$$,'42501','curator authentication required','update_ingredient rejects non-curators');
SELECT throws_ok($$SELECT unverify_ingredient(NULL::uuid, NULL::text)$$,'42501','curator authentication required','unverify_ingredient rejects non-curators');
SELECT throws_ok($$SELECT add_ingredient_alias(NULL::uuid, NULL::text)$$,'42501','curator authentication required','add_ingredient_alias rejects non-curators');
SELECT throws_ok($$SELECT remove_ingredient_alias(NULL::uuid)$$,'42501','curator authentication required','remove_ingredient_alias rejects non-curators');
SELECT throws_ok($$SELECT upsert_ingredient_profile(NULL::uuid, NULL::text, NULL::text, NULL::text)$$,'42501','curator authentication required','upsert_ingredient_profile rejects non-curators');
SELECT throws_ok($$SELECT delete_ingredient_profile(NULL::uuid)$$,'42501','curator authentication required','delete_ingredient_profile rejects non-curators');
SELECT throws_ok($$SELECT set_ingredient_functions(NULL::uuid, NULL::uuid[], NULL::text)$$,'42501','curator authentication required','set_ingredient_functions rejects non-curators');
SELECT throws_ok($$SELECT set_ingredient_tags(NULL::uuid, NULL::uuid[], NULL::text)$$,'42501','curator authentication required','set_ingredient_tags rejects non-curators');
SELECT throws_ok($$SELECT upsert_ingredient_note(NULL::uuid, NULL::uuid, NULL::text, NULL::text, NULL::int, NULL::text)$$,'42501','curator authentication required','upsert_ingredient_note rejects non-curators');
SELECT throws_ok($$SELECT delete_ingredient_note(NULL::uuid)$$,'42501','curator authentication required','delete_ingredient_note rejects non-curators');
SELECT throws_ok($$SELECT upsert_ingredient_warning(NULL::uuid, NULL::uuid, NULL::text, NULL::text, NULL::text, NULL::text, NULL::text)$$,'42501','curator authentication required','upsert_ingredient_warning rejects non-curators');
SELECT throws_ok($$SELECT delete_ingredient_warning(NULL::uuid)$$,'42501','curator authentication required','delete_ingredient_warning rejects non-curators');
SELECT throws_ok($$SELECT upsert_ingredient_regulation(NULL::uuid, NULL::uuid, NULL::text, NULL::text, NULL::text, NULL::text, NULL::text, NULL::text, NULL::date)$$,'42501','curator authentication required','upsert_ingredient_regulation rejects non-curators');
SELECT throws_ok($$SELECT delete_ingredient_regulation(NULL::uuid)$$,'42501','curator authentication required','delete_ingredient_regulation rejects non-curators');
SELECT throws_ok($$SELECT add_ingredient_source(NULL::uuid, NULL::text, NULL::text, NULL::text)$$,'42501','curator authentication required','add_ingredient_source rejects non-curators');
SELECT throws_ok($$SELECT remove_ingredient_source(NULL::uuid, NULL::uuid, NULL::text)$$,'42501','curator authentication required','remove_ingredient_source rejects non-curators');
SELECT throws_ok($$SELECT upsert_tag(NULL::text, NULL::text)$$,'42501','curator authentication required','upsert_tag rejects non-curators');
SELECT throws_ok($$SELECT upsert_function(NULL::text, NULL::text, NULL::text)$$,'42501','curator authentication required','upsert_function rejects non-curators');
SELECT throws_ok($$SELECT rename_tag(NULL::uuid, NULL::text)$$,'42501','curator authentication required','rename_tag rejects non-curators');
SELECT throws_ok($$SELECT rename_function(NULL::uuid, NULL::text)$$,'42501','curator authentication required','rename_function rejects non-curators');
SELECT throws_ok($$SELECT retry_submission_job(NULL::uuid)$$,'42501','curator authentication required','retry_submission_job rejects non-curators');
SELECT throws_ok($$SELECT approve_submission(NULL::uuid, NULL::jsonb, NULL::uuid, NULL::uuid, NULL::text, NULL::text)$$,'42501','curator authentication required','approve_submission rejects non-curators');
SELECT * FROM finish();
ROLLBACK;
