BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT no_plan();
SELECT is(cardinality(ingredient_function_catalog()), 74, 'catalog retains 74 official functions');
SELECT ok(ingredient_function_catalog() @> ARRAY[
  'humectant',
  'emollient',
  'occlusive',
  'skin_conditioning',
  'barrier_supporting',
  'soothing',
  'antioxidant',
  'exfoliating',
  'keratolytic',
  'anti_acne',
  'sebum_regulating',
  'antimicrobial',
  'skin_brightening',
  'pigmentation_regulating',
  'skin_renewal',
  'firming',
  'smoothing',
  'skin_protecting',
  'uv_filtering',
  'astringent',
  'absorbent_mattifying',
  'cooling',
  'warming',
  'deodorizing',
  'self_tanning',
  'solvent',
  'surfactant_cleansing',
  'emulsifier',
  'emulsion_stabilizer',
  'viscosity_controlling',
  'gelling',
  'film_forming',
  'preservative',
  'preservative_booster',
  'chelating',
  'ph_adjusting_buffering',
  'fragrance_perfuming',
  'colorant_opacifying',
  'abrasive',
  'anticaking',
  'anticorrosive',
  'antidandruff',
  'antifoaming',
  'antiplaque',
  'antiperspirant',
  'antistatic',
  'binding',
  'bleaching',
  'bulking',
  'denaturant',
  'depilatory',
  'detangling',
  'flavoring',
  'foam_boosting',
  'foaming',
  'hair_conditioning',
  'hair_dyeing',
  'hair_fixing',
  'hair_waving_or_straightening',
  'hydrotrope',
  'masking',
  'nail_conditioning',
  'oral_care',
  'oxidizing',
  'plasticizer',
  'propellant',
  'reducing',
  'refatting',
  'refreshing',
  'stabilizing',
  'surfactant',
  'tanning',
  'tonic',
  'uv_absorber'
], 'catalog retains every official slug');
SET LOCAL ROLE service_role;
SELECT is(add_ingredient_function(' Test-Skin-Barrier  Support '), 'test_skin_barrier_support', 'service role adds normalized function');
SELECT ok('test_skin_barrier_support' = ANY(ingredient_function_catalog()), 'new slug appears in catalog');
SELECT ok(ingredient_functions_are_valid(ARRAY['test_skin_barrier_support']), 'new slug passes ingredient validation');
SELECT ok(ingredient_functions_are_valid('{}') AND ingredient_functions_are_valid(NULL), 'empty and null function arrays remain valid');
SELECT is(add_ingredient_function('Humectant'), 'humectant', 'existing function succeeds');
SELECT is(add_ingredient_function('test__skin_barrier_support__'), 'test_skin_barrier_support', 'repeated and trailing underscores normalize');
RESET ROLE;
SELECT is((SELECT count(*)::int FROM ingredient_function_catalog_entries WHERE slug = 'humectant'), 1, 'existing function has no duplicate');
SELECT is((SELECT count(*)::int FROM ingredient_function_catalog_entries WHERE slug = 'test_skin_barrier_support'), 1, 'normalized function has no duplicate');
SELECT throws_ok(format('SELECT add_ingredient_function(%L)', value), 'P0001',
 'invalid ingredient function: use 1 to 64 letters, digits, or underscores, starting with a letter',
 'invalid function rejected: ' || coalesce(value, 'NULL'))
FROM unnest(ARRAY['', '   ', '---___ ', '!!!', 'a.b', '1function', repeat('a', 65), NULL]) AS value;
SELECT is(add_ingredient_function(repeat('a', 64)), repeat('a', 64), '64 character slug accepted');
INSERT INTO ingredients (id, inci_name, slug) VALUES
 ('53000000-0000-0000-0000-000000000001', 'Function Review Test', 'function-review-test');
INSERT INTO ingredient_enrichment_queue (ingredient_id, status)
VALUES ('53000000-0000-0000-0000-000000000001', 'pending_human');
SELECT lives_ok($$SELECT publish_ingredient_enrichment_review('53000000-0000-0000-0000-000000000001', NULL,
 ARRAY['test_skin_barrier_support'], ARRAY['Supports skin'], 'A test summary.', 'Test details.')$$, 'review can publish a newly added function');
SELECT is((SELECT functions FROM ingredient_information WHERE ingredient_id = '53000000-0000-0000-0000-000000000001'),
 ARRAY['test_skin_barrier_support'], 'published ingredient stores new slug');
SET LOCAL ROLE anon;
SELECT lives_ok($$SELECT ingredient_function_catalog()$$, 'anon can read catalog API');
SELECT throws_ok($$SELECT add_ingredient_function('forbidden_function')$$, '42501',
 'permission denied for function add_ingredient_function', 'anon cannot add functions');
SELECT throws_ok($$INSERT INTO ingredient_function_catalog_entries (slug) VALUES ('forbidden_function')$$,
 '42501', NULL, 'anon cannot insert catalog rows');
SELECT throws_ok($$UPDATE ingredient_function_catalog_entries SET slug = 'forbidden_function' WHERE slug = 'humectant'$$,
 '42501', NULL, 'anon cannot update catalog rows');
SELECT throws_ok($$DELETE FROM ingredient_function_catalog_entries WHERE slug = 'humectant'$$,
 '42501', NULL, 'anon cannot delete catalog rows');
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '52000000-0000-0000-0000-000000000001', true);
SELECT throws_ok($$SELECT add_ingredient_function('forbidden_function')$$,
 'P0001', 'not authorized: curator role required', 'authenticated non-curator cannot add functions');
SELECT throws_ok($$INSERT INTO ingredient_function_catalog_entries (slug) VALUES ('forbidden_function')$$,
 '42501', NULL, 'authenticated cannot insert catalog rows');
SELECT throws_ok($$UPDATE ingredient_function_catalog_entries SET slug = 'forbidden_function' WHERE slug = 'humectant'$$,
 '42501', NULL, 'authenticated cannot update catalog rows');
SELECT throws_ok($$DELETE FROM ingredient_function_catalog_entries WHERE slug = 'humectant'$$,
 '42501', NULL, 'authenticated cannot delete catalog rows');
RESET ROLE;
SELECT * FROM finish();
ROLLBACK;
