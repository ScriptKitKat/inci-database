BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT plan(23);

INSERT INTO ingredients(id, inci_name, slug) VALUES
  ('60000000-0000-0000-0000-000000000001', 'Water', 'water'),
  ('60000000-0000-0000-0000-000000000002', 'Watermelon Seed Oil', 'watermelon-seed-oil'),
  ('60000000-0000-0000-0000-000000000003', 'Rose Water', 'rose-water'),
  ('60000000-0000-0000-0000-000000000004', 'Niacinamide', 'niacinamide'),
  ('60000000-0000-0000-0000-000000000005', 'Hyaluronic Acid', 'hyaluronic-acid'),
  ('60000000-0000-0000-0000-000000000006', 'ORYZA SATIVA LEES WATER', 'oryza-sativa-lees-water')
ON CONFLICT (inci_name) DO NOTHING;

SET LOCAL ROLE service_role;
SELECT add_ingredient_alias('60000000-0000-0000-0000-000000000001', 'Aqua', 'synonym', 'en', 'test');
SELECT add_ingredient_alias('60000000-0000-0000-0000-000000000001', 'Eau', 'synonym', 'fr', 'test');
SELECT add_ingredient_alias('60000000-0000-0000-0000-000000000001', 'Purified Water', 'synonym', 'en', 'test');
SELECT add_ingredient_alias('60000000-0000-0000-0000-000000000004', 'Vitamin B3', 'synonym', 'en', 'test');
RESET ROLE;

SELECT ok(
  (SELECT id FROM search_ingredients('water') LIMIT 1) = '60000000-0000-0000-0000-000000000001'::uuid,
  'searching "water" returns Water ingredient first'
);

SELECT ok(
  (SELECT id FROM search_ingredients('aqua') LIMIT 1) = '60000000-0000-0000-0000-000000000001'::uuid,
  'searching "aqua" returns Water via alias'
);

SELECT ok(
  (SELECT matched_alias FROM search_ingredients('aqua') LIMIT 1) = 'Aqua',
  'searching "aqua" sets matched_alias'
);

SELECT ok(
  (SELECT id FROM search_ingredients('eau') LIMIT 1) = '60000000-0000-0000-0000-000000000001'::uuid,
  'searching "eau" returns Water via French alias'
);

SELECT ok(
  (SELECT matched_alias FROM search_ingredients('eau') LIMIT 1) = 'Eau',
  'searching "eau" sets matched_alias to Eau'
);

SELECT ok(
  (SELECT matched_alias FROM search_ingredients('water') LIMIT 1) IS NULL,
  'searching "water" (exact name) has null matched_alias'
);

SELECT ok(
  (SELECT match_tier FROM search_ingredients('water') LIMIT 1) = 1,
  'exact name match has tier 1'
);

SELECT ok(
  (SELECT match_tier FROM search_ingredients('aqua') LIMIT 1) = 2,
  'exact alias match has tier 2'
);

SELECT is(
  (SELECT array_agg(id ORDER BY ordinality) FROM search_ingredients('water') WITH ORDINALITY WHERE id IN (
    '60000000-0000-0000-0000-000000000001'::uuid,
    '60000000-0000-0000-0000-000000000002'::uuid,
    '60000000-0000-0000-0000-000000000003'::uuid
  )),
  ARRAY['60000000-0000-0000-0000-000000000001'::uuid, '60000000-0000-0000-0000-000000000002'::uuid, '60000000-0000-0000-0000-000000000003'::uuid],
  'Water ranks before Watermelon Seed Oil and Rose Water'
);

SELECT ok(
  (SELECT match_tier FROM search_ingredients('wat') WHERE id = '60000000-0000-0000-0000-000000000001'::uuid) = 3,
  'prefix match on name has tier 3'
);

SELECT ok(
  (SELECT match_tier FROM search_ingredients('aqu') WHERE id = '60000000-0000-0000-0000-000000000001'::uuid) = 4,
  'prefix match on alias has tier 4'
);

SELECT ok(
  (SELECT id FROM search_ingredients('niacinamid') LIMIT 1) = '60000000-0000-0000-0000-000000000004'::uuid,
  'typo "niacinamid" still finds Niacinamide via fuzzy'
);

SELECT ok(
  (SELECT id FROM search_ingredients('hyaluronc') LIMIT 1) = '60000000-0000-0000-0000-000000000005'::uuid,
  'typo "hyaluronc" still finds Hyaluronic Acid via fuzzy'
);

SELECT ok(
  (SELECT match_tier FROM search_ingredients('niacinamid') LIMIT 1) = 3,
  'prefix typo "niacinamid" matches Niacinamide at tier 3'
);

SELECT ok(
  (SELECT match_tier FROM search_ingredients('niacnamide') LIMIT 1) = 8,
  'true fuzzy typo "niacnamide" matches at tier 8'
);

SELECT is(
  (SELECT count(DISTINCT id)::int FROM search_ingredients('water')),
  (SELECT count(*)::int FROM search_ingredients('water')),
  'no duplicate ingredients in results'
);

SELECT is(
  (SELECT count(*)::int FROM search_ingredients('')),
  0,
  'empty input returns nothing'
);

SELECT is(
  (SELECT count(*)::int FROM search_ingredients('a')),
  0,
  'single-char input returns nothing'
);

SELECT is(
  (SELECT count(*)::int FROM search_ingredients('water', 0)),
  1,
  'limit 0 returns 1 (minimum bound)'
);

SELECT ok(
  (SELECT count(*)::int FROM search_ingredients('water', 200)) <= 100,
  'limit over 100 caps at 100'
);

DELETE FROM ingredient_aliases
WHERE ingredient_id = '60000000-0000-0000-0000-000000000006'
  AND inci_normalize(alias) IN ('water', 'aqua', 'eau', 'purified water', 'distilled water');

SELECT is(
  (SELECT count(*)::int FROM ingredient_aliases
   WHERE ingredient_id = '60000000-0000-0000-0000-000000000006'
     AND inci_normalize(alias) IN ('water', 'aqua', 'eau', 'purified water', 'distilled water')),
  0,
  'rice lees ingredient no longer has water aliases'
);

SELECT ok(
  (SELECT ingredient_id FROM match_ingredient('Aqua')) = '60000000-0000-0000-0000-000000000001'::uuid,
  'match_ingredient(Aqua) returns Water'
);

SELECT ok(
  (SELECT ingredient_id FROM match_ingredient('Eau')) = '60000000-0000-0000-0000-000000000001'::uuid,
  'match_ingredient(Eau) returns Water'
);

SELECT * FROM finish();
ROLLBACK;
