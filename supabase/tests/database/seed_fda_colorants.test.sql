BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT no_plan();

CREATE TEMP TABLE fda_expected(inci_name text PRIMARY KEY, cosing_ref_no text NOT NULL);
INSERT INTO fda_expected VALUES
  ('CI 42090','32756'),('CI 73015','32793'),('CI 42053','32754'),('CI 45430','32774'),
  ('CI 14700','32711'),('CI 16035','32725'),('CI 19140','32737'),('CI 15985','32724'),
  ('CI 77266','98573'),('CI 77267','32821'),('CI 20170','84483'),('CI 61570','32786'),
  ('CI 61565','32785'),('CI 59040','32781'),('CI 15510','32714'),('CI 45370','32768'),
  ('CI 45425','32773'),('CI 15850','32720'),('CI 26100','32744'),('CI 45380','32769'),
  ('CI 45410','32772'),('CI 73360','32794'),('CI 15800','32719'),('CI 17200','32730'),
  ('CI 15880','32722'),('CI 12085','32702'),('CI 60725','32783'),('CI 45350','32767'),
  ('CI 47005','32776'),('CI 47000','32775'),('CI 60730','32784'),('CI 10316','32696');

SELECT is((SELECT count(*) FROM fda_expected e JOIN ingredients i ON i.inci_name = e.inci_name
  WHERE i.merged_into_id IS NULL AND i.cosing_ref_no = e.cosing_ref_no AND i.verified_at IS NOT NULL
    AND EXISTS (SELECT 1 FROM ingredient_sources s JOIN sources src ON src.id = s.source_id
      WHERE s.ingredient_id = i.id AND s.supports = 'existence'
        AND src.url = 'https://ec.europa.eu/growth/tools-databases/cosing/details/' || e.cosing_ref_no)),
  32::bigint, 'all 32 FDA colorant CI rows are active, verified, and carry their CosIng ref and source');
SELECT is((SELECT count(*) FROM ingredients WHERE merged_into_id IS NULL AND inci_name IN (SELECT inci_name FROM fda_expected) AND (cas_no IS NULL OR ec_no IS NULL)),
  0::bigint, 'seeded CI rows carry CosIng CAS and EC numbers');
SELECT is((SELECT count(*) FROM ingredients i WHERE i.inci_name IN (SELECT inci_name FROM fda_expected) AND i.merged_into_id IS NULL
  AND NOT EXISTS (SELECT 1 FROM ingredient_functions f JOIN functions fn ON fn.id = f.function_id WHERE f.ingredient_id = i.id AND fn.label = 'COLORANT')),
  0::bigint, 'seeded CI rows carry the CosIng COLORANT function');

CREATE TEMP TABLE fda_alias_expected(alias text PRIMARY KEY, inci_name text NOT NULL);
INSERT INTO fda_alias_expected VALUES
  ('Violet 2','CI 60725'),('D&C Violet No. 2','CI 60725'),('D&C Violet 2','CI 60725'),('CI60725','CI 60725'),
  ('Ext. Violet 2','CI 60730'),('Ext. D&C Violet No. 2','CI 60730'),
  ('Red 40','CI 16035'),('Red 40 Lake','CI 16035'),('FD&C Red No. 40','CI 16035'),('Red 40 Aluminum Lake','CI 16035'),
  ('Yellow 5','CI 19140'),('Yellow 5 Lake','CI 19140'),('FD&C Yellow No. 5','CI 19140'),
  ('Yellow 6','CI 15985'),('Yellow 6 Lake','CI 15985'),
  ('Blue 1','CI 42090'),('Blue 1 Lake','CI 42090'),('FD&C Blue No. 1','CI 42090'),
  ('Blue 4','CI 42090'),('D&C Blue No. 4','CI 42090'),
  ('Blue 2','CI 73015'),('Red 3','CI 45430'),('Green 3','CI 42053'),('Red 4','CI 14700'),
  ('Black 2','CI 77266'),('D&C Black No. 2','CI 77266'),('Black 3','CI 77267'),('Brown 1','CI 20170'),
  ('Red 6','CI 15850'),('Red 7','CI 15850'),('Red 7 Lake','CI 15850'),('D&C Red No. 6','CI 15850'),
  ('Orange 10','CI 45425'),('Orange 11','CI 45425'),
  ('Red 21','CI 45380'),('Red 22','CI 45380'),('Red 27','CI 45410'),('Red 28','CI 45410'),
  ('Yellow 7','CI 45350'),('Yellow 8','CI 45350'),('Ext. Yellow 7','CI 10316'),('Ext. D&C Yellow No. 7','CI 10316'),
  ('Yellow 10','CI 47005'),('Yellow 11','CI 47000'),('Red 30','CI 73360'),('Red 33','CI 17200');

SELECT is((SELECT count(*) FROM fda_alias_expected x JOIN ingredients i ON i.inci_name = x.inci_name AND i.merged_into_id IS NULL
  JOIN ingredient_aliases a ON a.ingredient_id = i.id AND a.alias_normalized = inci_normalize(x.alias)),
  (SELECT count(*) FROM fda_alias_expected), 'key US FDA aliases are attached to the expected CI rows');
SELECT is((SELECT count(*) FROM fda_alias_expected x
  JOIN LATERAL deterministic_ingredient_match(x.alias) m ON true
  JOIN ingredients i ON i.id = m.id WHERE i.inci_name = x.inci_name),
  (SELECT count(*) FROM fda_alias_expected), 'key US FDA aliases resolve to the expected CI rows through token matching');
SELECT is((SELECT count(*) FROM ingredient_aliases a JOIN ingredients i ON i.id = a.ingredient_id
  WHERE i.inci_name IN (SELECT inci_name FROM fda_expected)), 308::bigint, 'all 308 FDA colorant aliases are seeded');
SELECT is((SELECT count(*) FROM ingredient_aliases a JOIN ingredients i ON i.id = a.ingredient_id
  JOIN ingredients o ON o.merged_into_id IS NULL AND o.id <> i.id AND inci_normalize(o.inci_name) = a.alias_normalized
  WHERE i.inci_name IN (SELECT inci_name FROM fda_expected)), 0::bigint, 'no seeded alias shadows another active ingredient name');

INSERT INTO ingredients(id, inci_name) VALUES
  ('70000000-0000-0000-0000-000000000001','Violet 2'),
  ('70000000-0000-0000-0000-000000000002','Red 40 Lake');
INSERT INTO ingredient_aliases(ingredient_id, alias, alias_normalized) VALUES ('70000000-0000-0000-0000-000000000001','Violet Two','violet two');
INSERT INTO brands(id, name) VALUES ('70000000-0000-0000-0000-000000000010','FDA Seed Brand');
INSERT INTO products(id, brand_id, name) VALUES ('70000000-0000-0000-0000-000000000011','70000000-0000-0000-0000-000000000010','FDA Seed Product');
INSERT INTO product_formulas(id, product_id, version, approved_at) VALUES ('70000000-0000-0000-0000-000000000012','70000000-0000-0000-0000-000000000011',1,now());
INSERT INTO product_ingredients(formula_id, position, raw_text, ingredient_id) VALUES ('70000000-0000-0000-0000-000000000012',0,'Violet 2','70000000-0000-0000-0000-000000000001');
INSERT INTO submissions(id, brand_name, product_name, raw_ingredient_text, fingerprint) VALUES ('70000000-0000-0000-0000-000000000020','FDA Seed Brand','FDA Seed Product','Violet 2, Red 40 Lake','fda-seed-fp');
INSERT INTO submission_tokens(submission_id, position, raw_text, normalized, ingredient_id, suggested_ingredient_id) VALUES
  ('70000000-0000-0000-0000-000000000020',0,'Violet 2','violet 2','70000000-0000-0000-0000-000000000001',NULL),
  ('70000000-0000-0000-0000-000000000020',1,'Red 40 Lake','red 40 lake',NULL,'70000000-0000-0000-0000-000000000002');

SELECT lives_ok($$SELECT seed_fda_cosmetic_colorants()$$, 'rerunning the seed with pre-existing FDA-named rows succeeds');
SELECT lives_ok($$SELECT seed_fda_cosmetic_colorants()$$, 'rerunning the seed again is idempotent');

SELECT is((SELECT merged_into_id FROM ingredients WHERE id = '70000000-0000-0000-0000-000000000001'),
  (SELECT id FROM ingredients WHERE inci_name = 'CI 60725' AND merged_into_id IS NULL), 'pre-existing Violet 2 row is merged into CI 60725');
SELECT is((SELECT merged_into_id FROM ingredients WHERE id = '70000000-0000-0000-0000-000000000002'),
  (SELECT id FROM ingredients WHERE inci_name = 'CI 16035' AND merged_into_id IS NULL), 'pre-existing Red 40 Lake row is merged into CI 16035');
SELECT is((SELECT i.inci_name FROM product_ingredients p JOIN ingredients i ON i.id = p.ingredient_id WHERE p.formula_id = '70000000-0000-0000-0000-000000000012'),
  'CI 60725', 'product formula link moves from Violet 2 to CI 60725');
SELECT is((SELECT i.inci_name FROM submission_tokens t JOIN ingredients i ON i.id = t.ingredient_id WHERE t.submission_id = '70000000-0000-0000-0000-000000000020' AND t.position = 0),
  'CI 60725', 'submission token link moves from Violet 2 to CI 60725');
SELECT is((SELECT i.inci_name FROM submission_tokens t JOIN ingredients i ON i.id = t.suggested_ingredient_id WHERE t.submission_id = '70000000-0000-0000-0000-000000000020' AND t.position = 1),
  'CI 16035', 'submission token suggestion moves from Red 40 Lake to CI 16035');
SELECT is((SELECT i.inci_name FROM ingredient_aliases a JOIN ingredients i ON i.id = a.ingredient_id WHERE a.alias = 'Violet Two'),
  'CI 60725', 'aliases of the merged Violet 2 row move to CI 60725');
SELECT is((SELECT i.inci_name FROM ingredients i JOIN LATERAL deterministic_ingredient_match('Violet 2') m ON m.id = i.id),
  'CI 60725', 'Violet 2 resolves to CI 60725 after the merge');
SELECT is((SELECT count(*) FROM ingredients WHERE merged_into_id IS NULL AND inci_name IN (SELECT inci_name FROM fda_expected)),
  32::bigint, 'reruns do not duplicate CI rows');
SELECT is((SELECT count(*) FROM ingredients WHERE merged_into_id IS NULL AND cosing_ref_no IN (SELECT cosing_ref_no FROM fda_expected)),
  32::bigint, 'each seeded CosIng ref belongs to exactly one active row');
SELECT is((SELECT count(*) FROM ingredient_aliases a JOIN ingredients i ON i.id = a.ingredient_id
  WHERE i.inci_name IN (SELECT inci_name FROM fda_expected)), 309::bigint, 'reruns keep aliases unique apart from the carried-over Violet Two alias');
SELECT ok(NOT has_function_privilege('authenticated','public.seed_fda_cosmetic_colorants()','EXECUTE'), 'seed function is not exposed to authenticated users');

SELECT * FROM finish();
ROLLBACK;
