BEGIN;

CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;

SELECT plan(47);

INSERT INTO brands(id,name,slug) VALUES
  ('30000000-0000-0000-0000-000000000301', 'Revision test brand', 'revision-test-brand');

INSERT INTO ingredients(id,inci_name,slug) VALUES
  ('30000000-0000-0000-0000-000000000101', 'Revision a', 'revision-a'),
  ('30000000-0000-0000-0000-000000000102', 'Revision b', 'revision-b'),
  ('30000000-0000-0000-0000-000000000103', 'Revision c', 'revision-c');

INSERT INTO products(id,name,slug,brand_id) VALUES
  ('30000000-0000-0000-0000-000000000001', 'Revision product 1', 'revision-product-1', '30000000-0000-0000-0000-000000000301'),
  ('30000000-0000-0000-0000-000000000002', 'Revision product 2', 'revision-product-2', '30000000-0000-0000-0000-000000000301'),
  ('30000000-0000-0000-0000-000000000003', 'Revision product 3', 'revision-product-3', '30000000-0000-0000-0000-000000000301');

INSERT INTO product_ingredients(product_id,ingredient_id,position) VALUES
  ('30000000-0000-0000-0000-000000000001','30000000-0000-0000-0000-000000000101',1),
  ('30000000-0000-0000-0000-000000000001','30000000-0000-0000-0000-000000000102',2),
  ('30000000-0000-0000-0000-000000000001','30000000-0000-0000-0000-000000000103',3),
  ('30000000-0000-0000-0000-000000000002','30000000-0000-0000-0000-000000000103',1),
  ('30000000-0000-0000-0000-000000000003','30000000-0000-0000-0000-000000000101',1);

INSERT INTO product_submissions(id,brand_name,product_name,raw_ingredient_text,status,product_id,processed_at) VALUES
  ('30000000-0000-0000-0000-000000000201', 'Brand','Product','A,B,C','approved','30000000-0000-0000-0000-000000000001','2026-11-29'),
  ('30000000-0000-0000-0000-000000000202', 'Brand','Product','A,B,C','approved','30000000-0000-0000-0000-000000000001','2026-11-30');

SELECT is(
  (SELECT published FROM products WHERE id='30000000-0000-0000-0000-000000000001'),
  true,
  'products default to published'
);

SET LOCAL ROLE anon;

SELECT is(
  (SELECT count(*)::INT FROM products WHERE id='30000000-0000-0000-0000-000000000001'),
  1,
  'anon reads published product'
);

SELECT is(
  (SELECT count(*)::INT FROM product_ingredients WHERE product_id='30000000-0000-0000-0000-000000000001'),
  3,
  'anon reads published ingredients'
);

SELECT throws_ok(
  $$SELECT unpublish_product('30000000-0000-0000-0000-000000000001', 'Incorrect matches')$$,
  '42501',
  'permission denied for function unpublish_product'
);

SELECT throws_ok(
  $$SELECT revise_product_ingredients('30000000-0000-0000-0000-000000000001', ARRAY['30000000-0000-0000-0000-000000000102', '30000000-0000-0000-0000-000000000101']::UUID[])$$,
  '42501',
  'permission denied for function revise_product_ingredients'
);

RESET ROLE;

SET LOCAL ROLE authenticated;

SELECT set_config('request.jwt.claim.sub', '30000000-0000-0000-0000-000000000401', true);

SELECT is(
  (SELECT count(*)::INT FROM products WHERE id='30000000-0000-0000-0000-000000000001'),
  1,
  'authenticated reads published product'
);

SELECT is(
  (SELECT count(*)::INT FROM product_ingredients WHERE product_id='30000000-0000-0000-0000-000000000001'),
  3,
  'authenticated reads published ingredients'
);

SELECT throws_ok(
  $$SELECT unpublish_product('30000000-0000-0000-0000-000000000001', 'Incorrect matches')$$,
  'P0001',
  'not authorized: curator role required'
);

SELECT throws_ok(
  $$SELECT revise_product_ingredients('30000000-0000-0000-0000-000000000001', ARRAY['30000000-0000-0000-0000-000000000102', '30000000-0000-0000-0000-000000000101']::UUID[])$$,
  'P0001',
  'not authorized: curator role required'
);

RESET ROLE;

SELECT set_config('request.jwt.claim.sub', '', true);

SET LOCAL ROLE service_role;

SELECT throws_ok(
  $$SELECT unpublish_product('30000000-0000-0000-0000-000000000001', ' short ')$$,
  'P0001',
  'pull-back reason must be at least 10 characters'
);

SELECT throws_ok(
  $$SELECT unpublish_product('30000000-0000-0000-0000-000000000999', 'Incorrect matches')$$,
  'P0001',
  'product 30000000-0000-0000-0000-000000000999 not found'
);

SELECT lives_ok(
  $$SELECT unpublish_product('30000000-0000-0000-0000-000000000001', ' Incorrect matches ', 'Priscilla')$$,
  'service hides product'
);

SELECT lives_ok(
  $$SELECT unpublish_product('30000000-0000-0000-0000-000000000001', 'Incorrect matches', 'Priscilla')$$,
  'repeat hide succeeds'
);

SELECT is(
  (SELECT count(*)::INT FROM submission_audit WHERE submission_id='30000000-0000-0000-0000-000000000202' AND action='unpublish'),
  1,
  'repeat hide does not spam audit'
);

SELECT is(
  (SELECT count(*)::INT FROM submission_audit WHERE submission_id='30000000-0000-0000-0000-000000000201'),
  0,
  'audit attaches to latest approved submission'
);

SELECT is(
  (SELECT payload FROM submission_audit WHERE submission_id='30000000-0000-0000-0000-000000000202' AND action='unpublish'),
  jsonb_build_object('product_id', '30000000-0000-0000-0000-000000000001'::UUID, 'reason', 'Incorrect matches'),
  'unpublish audit has product and trimmed reason'
);

SELECT is(
  (SELECT actor FROM submission_audit WHERE submission_id='30000000-0000-0000-0000-000000000202' AND action='unpublish'),
  'Priscilla',
  'unpublish audit has reviewer'
);

SELECT is(
  (SELECT count(*)::INT FROM products WHERE id='30000000-0000-0000-0000-000000000001'),
  1,
  'hide retains product'
);

SELECT is(
  (SELECT count(*)::INT FROM product_ingredients WHERE product_id='30000000-0000-0000-0000-000000000001'),
  3,
  'hide retains ingredients'
);

RESET ROLE; SET LOCAL ROLE anon;

SELECT is(
  (SELECT count(*)::INT FROM products WHERE id='30000000-0000-0000-0000-000000000001'),
  0,
  'anon cannot read hidden product'
);

SELECT is(
  (SELECT count(*)::INT FROM product_ingredients WHERE product_id='30000000-0000-0000-0000-000000000001'),
  0,
  'anon cannot read hidden ingredients'
);

SELECT is(
  (SELECT count(*)::INT FROM products WHERE id='30000000-0000-0000-0000-000000000002'),
  1,
  'anon still reads published product'
);

RESET ROLE; SET LOCAL ROLE authenticated;

SELECT is(
  (SELECT count(*)::INT FROM products WHERE id='30000000-0000-0000-0000-000000000001'),
  0,
  'authenticated cannot read hidden product'
);

SELECT is(
  (SELECT count(*)::INT FROM product_ingredients WHERE product_id='30000000-0000-0000-0000-000000000001'),
  0,
  'authenticated cannot read hidden ingredients'
);

SELECT is(
  (SELECT count(*)::INT FROM products WHERE id='30000000-0000-0000-0000-000000000002'),
  1,
  'authenticated still reads published product'
);

RESET ROLE; SET LOCAL ROLE service_role;

SELECT lives_ok(
  $$SELECT unpublish_product('30000000-0000-0000-0000-000000000003', 'Legacy bad formula')$$,
  'legacy product hides without a submission'
);

SELECT ok(
  (SELECT NOT published AND unpublished_reason='Legacy bad formula' AND unpublished_at IS NOT NULL FROM products WHERE id='30000000-0000-0000-0000-000000000003'),
  'legacy hide retains reason and time'
);

SELECT throws_ok(
  $$SELECT revise_product_ingredients('30000000-0000-0000-0000-000000000001', NULL::UUID[])$$,
  'P0001',
  'product must keep at least one ingredient'
);

SELECT throws_ok(
  $$SELECT revise_product_ingredients('30000000-0000-0000-0000-000000000001', '{}'::UUID[])$$,
  'P0001',
  'product must keep at least one ingredient'
);

SELECT throws_ok(
  $$SELECT revise_product_ingredients('30000000-0000-0000-0000-000000000001', ARRAY[NULL]::UUID[])$$,
  'P0001',
  'ingredient list must not contain nulls'
);

SELECT throws_ok(
  $$SELECT revise_product_ingredients('30000000-0000-0000-0000-000000000001', ARRAY['30000000-0000-0000-0000-000000000999']::UUID[])$$,
  'P0001',
  'ingredient list contains unknown ids'
);

SELECT throws_ok(
  $$SELECT revise_product_ingredients('30000000-0000-0000-0000-000000000999', ARRAY['30000000-0000-0000-0000-000000000101']::UUID[])$$,
  'P0001',
  'product 30000000-0000-0000-0000-000000000999 not found'
);

SELECT throws_ok(
  $$SELECT revise_product_ingredients('30000000-0000-0000-0000-000000000001', ARRAY['30000000-0000-0000-0000-000000000103']::UUID[])$$,
  'P0001',
  'another product already has this ordered formula'
);

SELECT is(
  (SELECT array_agg(ingredient_id ORDER BY position) FROM product_ingredients WHERE product_id='30000000-0000-0000-0000-000000000001'),
  ARRAY['30000000-0000-0000-0000-000000000101', '30000000-0000-0000-0000-000000000102', '30000000-0000-0000-0000-000000000103']::UUID[],
  'invalid revisions preserve formula'
);

SELECT lives_ok(
  $$SELECT revise_product_ingredients('30000000-0000-0000-0000-000000000001', ARRAY['30000000-0000-0000-0000-000000000102', '30000000-0000-0000-0000-000000000101']::UUID[], 'Priscilla')$$,
  'service reorders and removes on hidden product'
);

SELECT is(
  (SELECT array_agg(ingredient_id ORDER BY position) FROM product_ingredients WHERE product_id='30000000-0000-0000-0000-000000000001'),
  ARRAY['30000000-0000-0000-0000-000000000102', '30000000-0000-0000-0000-000000000101']::UUID[],
  'reorder and removal persist'
);

SELECT lives_ok(
  $$SELECT revise_product_ingredients('30000000-0000-0000-0000-000000000001', ARRAY['30000000-0000-0000-0000-000000000103', '30000000-0000-0000-0000-000000000101']::UUID[], 'Priscilla')$$,
  'service swaps catalog match'
);

SELECT is(
  (SELECT array_agg(ingredient_id ORDER BY position) FROM product_ingredients WHERE product_id='30000000-0000-0000-0000-000000000001'),
  ARRAY['30000000-0000-0000-0000-000000000103', '30000000-0000-0000-0000-000000000101']::UUID[],
  'swap persists'
);

SELECT is(
  (SELECT array_agg(position ORDER BY position) FROM product_ingredients WHERE product_id='30000000-0000-0000-0000-000000000001'),
  ARRAY[1,2],
  'positions are contiguous and one based'
);

SELECT is(
  (SELECT published FROM products WHERE id='30000000-0000-0000-0000-000000000001'),
  false,
  'revision does not republish'
);

SELECT is(
  (SELECT count(*)::INT FROM submission_audit WHERE submission_id='30000000-0000-0000-0000-000000000202' AND action='revise_ingredients' AND actor='Priscilla' AND payload=jsonb_build_object('product_id','30000000-0000-0000-0000-000000000001'::UUID,'previous_ingredient_ids',ARRAY['30000000-0000-0000-0000-000000000102', '30000000-0000-0000-0000-000000000101']::UUID[],'new_ingredient_ids',ARRAY['30000000-0000-0000-0000-000000000103', '30000000-0000-0000-0000-000000000101']::UUID[])),
  1,
  'revision audit includes previous and new formula and actor'
);

SELECT lives_ok(
  $$SELECT revise_product_ingredients('30000000-0000-0000-0000-000000000003', ARRAY['30000000-0000-0000-0000-000000000101', '30000000-0000-0000-0000-000000000102']::UUID[])$$,
  'legacy product can be revised without submission'
);

SELECT lives_ok(
  $$SELECT revise_product_ingredients('30000000-0000-0000-0000-000000000001', ARRAY['30000000-0000-0000-0000-000000000103', '30000000-0000-0000-0000-000000000101']::UUID[], 'Priscilla')$$,
  'unchanged revision preserves existing submission audit behavior'
);
SELECT is((SELECT count(*)::int FROM submission_audit WHERE submission_id='30000000-0000-0000-0000-000000000202' AND action='revise_ingredients'), 3, 'unchanged revision still records submission action');

SELECT is((SELECT count(*)::int FROM curator_audit WHERE entity_id='30000000-0000-0000-0000-000000000001' AND action='unpublish'), 1, 'linked unpublish also audits product once');
SELECT is((SELECT count(*)::int FROM curator_audit WHERE entity_id='30000000-0000-0000-0000-000000000001' AND action='revise_ingredients'), 2, 'linked revisions also audit product');
SELECT is((SELECT count(*)::int FROM curator_audit WHERE entity_id='30000000-0000-0000-0000-000000000003'), 2, 'legacy unpublish and revision audit product');

RESET ROLE;

SELECT * FROM finish();

ROLLBACK;
