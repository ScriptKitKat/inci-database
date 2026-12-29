BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT no_plan();
SELECT is((SELECT count(*) FROM eu_fragrance_allergens),81::bigint,'81 EU fragrance allergens');
SELECT is((SELECT count(*) FROM echa_skin_sensitizers),826::bigint,'826 ECHA sensitizers');
SELECT is((SELECT count(*) FROM fda_cosmetic_restrictions),9::bigint,'9 FDA restrictions');
SELECT is(parse_cas_numbers('68-26-8 / 11103-57-4'),ARRAY['68-26-8','11103-57-4'],'slash CAS parsing');
SELECT is(parse_cas_numbers('26172-55-4, 2682-20-4, 55965-84-9'),ARRAY['26172-55-4','2682-20-4','55965-84-9'],'comma CAS parsing');
SELECT is(parse_cas_numbers('69-72-7[1]/ 824-35-1[2]; 69-72-7'),ARRAY['69-72-7','824-35-1'],'annotations and duplicates');
SELECT is(parse_cas_numbers('123456789-12-3 1-23-4 78-70-66'),ARRAY[]::text[],'malformed CAS excluded');
SELECT is(parse_cas_numbers(NULL),ARRAY[]::text[],'NULL CAS yields empty array');
SELECT set_config('request.jwt.claims','{"role":"service_role"}',true);
CREATE TEMP TABLE regulation_ids(key text PRIMARY KEY, id uuid);
WITH inserted AS (
  INSERT INTO ingredients(inci_name) VALUES ('Linalool'),('Methylisothiazolinone'),('Hexachlorophene'),('Bithionol'),('Glycerin'),('Mercurialis Annua Extract'),('Thimerosal'),('CAS refresh candidate') RETURNING id, inci_name
) INSERT INTO regulation_ids SELECT inci_name, id FROM inserted;
SELECT apply_cosing_verification((SELECT id FROM regulation_ids WHERE key='Linalool'),'{"substanceId":"990101","inciName":"Linalool","casNo":"78-70-6","annexEntries":[{"annex":"III","referenceNo":"84","conditions":"Label above 0.001% leave-on / 0.01% rinse-off"}]}');
SELECT ok(EXISTS(SELECT 1 FROM ingredient_regulatory_flags WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='Linalool') AND source='eu_fragrance_allergen' AND reference_key='84' AND details->>'leave_on_threshold_percent'='0.001' AND details->>'rinse_off_threshold_percent'='0.01'),'Linalool allergen thresholds');
SELECT ok(EXISTS(SELECT 1 FROM ingredient_regulatory_flags WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='Linalool') AND source='echa_skin_sensitizer' AND reference_key='603-235-00-2' AND details->>'classification'='Skin Sens. 1B' AND details->>'hazard_statement'='H317'),'Linalool ECHA classification');
SELECT apply_cosing_verification((SELECT id FROM regulation_ids WHERE key='Methylisothiazolinone'),'{"substanceId":"990102","inciName":"Methylisothiazolinone","casNo":"2682-20-4","annexEntries":[{"annex":"V","referenceNo":"57","maxConcentration":"0,0015 % Rinse-off products","productTypes":"Rinse-off","conditions":"Rinse-off only"},{"annex":"V","referenceNo":"39","maxConcentration":"0.0015%"}]}');
SELECT ok(EXISTS(SELECT 1 FROM ingredient_regulatory_flags WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='Methylisothiazolinone') AND source='echa_skin_sensitizer' AND reference_key='613-326-00-9' AND details->>'classification'='Skin Sens. 1A'),'MIT ECHA classification');
SELECT is((SELECT count(*) FROM ingredient_regulatory_flags WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='Methylisothiazolinone') AND source='eu_fragrance_allergen'),0::bigint,'MIT is not EU fragrance allergen');
SELECT is((SELECT count(*) FROM ingredient_eu_annex_entries WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='Methylisothiazolinone') AND annex='V' AND status='allowed'),2::bigint,'two preservative entries stored');
SELECT ok(EXISTS(SELECT 1 FROM ingredient_eu_annex_entries WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='Methylisothiazolinone') AND reference_no='57' AND max_concentration='0,0015 % Rinse-off products' AND product_types='Rinse-off' AND conditions='Rinse-off only'),'annex details stored');
SELECT apply_cosing_verification((SELECT id FROM regulation_ids WHERE key='Methylisothiazolinone'),'{"substanceId":"990102","inciName":"Methylisothiazolinone","annexEntries":[{"annex":"III","referenceNo":"100","conditions":"Updated"}]}');
SELECT is((SELECT count(*) FROM ingredient_eu_annex_entries WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='Methylisothiazolinone')),1::bigint,'reverification replaces annex entries');
SELECT is((SELECT status FROM ingredient_eu_annex_entries WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='Methylisothiazolinone')),'restricted','Annex III status derived');
SELECT apply_cosing_verification((SELECT id FROM regulation_ids WHERE key='Methylisothiazolinone'),'{"substanceId":"990102","inciName":"Methylisothiazolinone"}');
SELECT is((SELECT count(*) FROM ingredient_eu_annex_entries WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='Methylisothiazolinone')),1::bigint,'omitted annex data preserves entries');
SELECT apply_cosing_verification((SELECT id FROM regulation_ids WHERE key='Methylisothiazolinone'),'{"substanceId":"990102","inciName":"Methylisothiazolinone","annexEntries":[]}');
SELECT is((SELECT count(*) FROM ingredient_eu_annex_entries WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='Methylisothiazolinone')),0::bigint,'explicit empty annex data clears entries');
SELECT apply_cosing_verification((SELECT id FROM regulation_ids WHERE key='Hexachlorophene'),'{"substanceId":"990103","inciName":"Hexachlorophene","casNo":"70-30-4","annexEntries":[{"annex":"II","referenceNo":"371"}]}');
SELECT ok(EXISTS(SELECT 1 FROM ingredient_regulatory_flags WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='Hexachlorophene') AND source='fda_cosmetic' AND reference_key='21 CFR 250.250' AND details->>'status'='restricted'),'hexachlorophene FDA restriction');
SELECT is((SELECT status FROM ingredient_eu_annex_entries WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='Hexachlorophene')),'prohibited','Annex II is prohibited');
SELECT apply_cosing_verification((SELECT id FROM regulation_ids WHERE key='Bithionol'),'{"substanceId":"990104","inciName":"Bithionol","casNo":"97-18-7"}');
SELECT ok(EXISTS(SELECT 1 FROM ingredient_regulatory_flags WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='Bithionol') AND source='fda_cosmetic' AND reference_key='21 CFR 700.11' AND details->>'status'='prohibited'),'bithionol FDA prohibition');
SELECT apply_cosing_verification((SELECT id FROM regulation_ids WHERE key='Glycerin'),'{"substanceId":"990105","inciName":"Glycerin","casNo":"56-81-5","annexEntries":[]}');
SELECT is((SELECT count(*) FROM ingredient_regulatory_flags WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='Glycerin')),0::bigint,'Glycerin has no flags');
SELECT is((SELECT count(*) FROM ingredient_regulatory_flags WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='Mercurialis Annua Extract')),0::bigint,'Mercurialis does not match mercury');
SELECT ok(EXISTS(SELECT 1 FROM ingredient_regulatory_flags WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='Thimerosal') AND source='fda_cosmetic' AND reference_key='21 CFR 700.13'),'Thimerosal matches mercury name pattern');
UPDATE ingredients SET cas_no='78-70-6' WHERE id=(SELECT id FROM regulation_ids WHERE key='CAS refresh candidate');
SELECT is((SELECT count(*) FROM ingredient_regulatory_flags WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='CAS refresh candidate')),2::bigint,'CAS update enriches automatically');
UPDATE ingredients SET cas_no='56-81-5' WHERE id=(SELECT id FROM regulation_ids WHERE key='CAS refresh candidate');
SELECT is((SELECT count(*) FROM ingredient_regulatory_flags WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='CAS refresh candidate')),0::bigint,'CAS update removes stale flags');
UPDATE ingredients SET inci_name='linalool', cas_no=NULL WHERE id=(SELECT id FROM regulation_ids WHERE key='CAS refresh candidate');
SELECT is((SELECT count(*) FROM ingredient_regulatory_flags WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='CAS refresh candidate') AND source='eu_fragrance_allergen'),1::bigint,'name-only allergen match ignores case');
SELECT refresh_ingredient_regulatory_flags((SELECT id FROM regulation_ids WHERE key='CAS refresh candidate'));
SELECT is((SELECT count(*) FROM ingredient_regulatory_flags WHERE ingredient_id=(SELECT id FROM regulation_ids WHERE key='CAS refresh candidate')),1::bigint,'refresh is idempotent');
INSERT INTO submissions(id,brand_name,product_name,raw_ingredient_text,fingerprint,status) VALUES ('94000000-0000-0000-0000-000000000001','Regulation Brand','Regulation Cream','Regulation Novel, Glycerin, Bithionol','regulation-test','pending');
INSERT INTO submission_jobs(submission_id,locked_at) VALUES ('94000000-0000-0000-0000-000000000001','2026-12-29T00:00:00Z');
SELECT lives_ok($$SELECT complete_submission_verification('94000000-0000-0000-0000-000000000001','2026-12-29T00:00:00Z',jsonb_build_array(
 jsonb_build_object('position',0,'raw_text','Regulation Novel','evidence',jsonb_build_object('cosing_record',jsonb_build_object('substanceId','990106','inciName','Regulation Novel','casNo','78-70-6','annexEntries',jsonb_build_array(jsonb_build_object('annex','III','referenceNo','84','conditions','Label above thresholds'))))),
 jsonb_build_object('position',1,'raw_text','Glycerin','suggested_ingredient_id',(SELECT id FROM regulation_ids WHERE key='Glycerin'),'suggestion_source','exact'),
 jsonb_build_object('position',2,'raw_text','Bithionol','suggested_ingredient_id',(SELECT id FROM regulation_ids WHERE key='Bithionol'),'suggestion_source','exact')
))$$,'complete submission verification accepts regulatory payload');
SELECT is((SELECT count(*) FROM ingredient_regulatory_flags f JOIN ingredients i ON i.id=f.ingredient_id WHERE i.inci_name='Regulation Novel'),2::bigint,'submission completion enriches CAS');
SELECT ok(EXISTS(SELECT 1 FROM ingredient_eu_annex_entries e JOIN ingredients i ON i.id=e.ingredient_id WHERE i.inci_name='Regulation Novel' AND e.annex='III' AND e.reference_no='84' AND e.conditions='Label above thresholds'),'submission completion stores annex entries');
SELECT ok(has_table_privilege('anon','eu_fragrance_allergens','SELECT'),'reference catalog readable');
SELECT ok(NOT has_table_privilege('authenticated','ingredient_regulatory_flags','INSERT'),'derived flags cannot be edited');
SELECT ok(NOT has_function_privilege('authenticated','refresh_ingredient_regulatory_flags(uuid)','EXECUTE'),'internal refresh is private');
SELECT * FROM finish();
ROLLBACK;
