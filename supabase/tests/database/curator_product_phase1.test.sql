BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT plan(43);
INSERT INTO brands(id,name,slug) VALUES ('40000000-0000-0000-0000-000000000301','Phase brand','phase-brand'), ('40000000-0000-0000-0000-000000000302','Other phase brand','other-phase-brand');
INSERT INTO products(id,name,slug,brand_id) VALUES ('40000000-0000-0000-0000-000000000001','Phase product','original-phase-slug','40000000-0000-0000-0000-000000000301'), ('40000000-0000-0000-0000-000000000002','Occupied name','other-phase-brand-renamed','40000000-0000-0000-0000-000000000302');
INSERT INTO ingredients(id,inci_name,slug) VALUES ('40000000-0000-0000-0000-000000000101','Phase ingredient','phase-ingredient');
SET LOCAL ROLE anon;

SELECT throws_ok($$SELECT republish_product('40000000-0000-0000-0000-000000000001', 'Corrected label')$$, '42501', 'permission denied for function republish_product');

SELECT throws_ok($$SELECT update_product_details('40000000-0000-0000-0000-000000000001', 'Name', '40000000-0000-0000-0000-000000000301', NULL)$$, '42501', 'permission denied for function update_product_details');

SELECT throws_ok($$SELECT * FROM curator_audit$$, '42501', 'permission denied for table curator_audit');

RESET ROLE;

SET LOCAL ROLE authenticated;

SELECT set_config('request.jwt.claim.sub', '40000000-0000-0000-0000-000000000999', true);

SELECT throws_ok($$SELECT republish_product('40000000-0000-0000-0000-000000000001', 'Corrected label')$$, 'P0001', 'not authorized: curator role required');

SELECT throws_ok($$SELECT update_product_details('40000000-0000-0000-0000-000000000001', 'Name', '40000000-0000-0000-0000-000000000301', NULL)$$, 'P0001', 'not authorized: curator role required');

SELECT throws_ok($$SELECT * FROM curator_audit$$, '42501', 'permission denied for table curator_audit');

RESET ROLE;

SELECT set_config('request.jwt.claim.sub', '', true);

SET LOCAL ROLE service_role;

SELECT throws_ok($$SELECT republish_product('40000000-0000-0000-0000-000000000001', ' short ')$$, 'P0001', 'republish reason must be at least 10 characters');

SELECT throws_ok($$SELECT republish_product('40000000-0000-0000-0000-000000000999', 'Corrected label')$$, 'P0001', 'product 40000000-0000-0000-0000-000000000999 not found');

SELECT lives_ok($$SELECT unpublish_product('40000000-0000-0000-0000-000000000001', ' Incorrect label ', 'Reviewer')$$, 'legacy pull back');

SELECT lives_ok($$SELECT unpublish_product('40000000-0000-0000-0000-000000000001', 'Incorrect label', 'Reviewer')$$, 'legacy repeated pull back');

SELECT is((SELECT count(*)::int FROM curator_audit WHERE entity_id='40000000-0000-0000-0000-000000000001' AND action='unpublish'), 1, 'one legacy unpublish audit');

SELECT ok((SELECT actor='Reviewer' AND reason='Incorrect label' AND before->'published'='true'::jsonb AND after->'published'='false'::jsonb AND after->>'unpublished_at' IS NOT NULL FROM curator_audit WHERE entity_id='40000000-0000-0000-0000-000000000001' AND action='unpublish'), 'unpublish snapshot');

RESET ROLE; SET LOCAL ROLE anon;

SELECT is((SELECT count(*)::int FROM products WHERE id='40000000-0000-0000-0000-000000000001'), 0, 'anon cannot read unpublished product');

RESET ROLE; SET LOCAL ROLE authenticated;

SELECT is((SELECT count(*)::int FROM products WHERE id='40000000-0000-0000-0000-000000000001'), 0, 'authenticated cannot read unpublished product');

RESET ROLE; SET LOCAL ROLE service_role;

SELECT lives_ok($$SELECT revise_product_ingredients('40000000-0000-0000-0000-000000000001', ARRAY['40000000-0000-0000-0000-000000000101']::uuid[], 'Reviewer')$$, 'legacy revision');

SELECT is((SELECT count(*)::int FROM curator_audit WHERE entity_id='40000000-0000-0000-0000-000000000001' AND action='revise_ingredients' AND actor='Reviewer' AND before=jsonb_build_object('ingredient_ids', '[]'::jsonb) AND after=jsonb_build_object('ingredient_ids', ARRAY['40000000-0000-0000-0000-000000000101']::uuid[])), 1, 'legacy ordered revision audit');

SELECT lives_ok($$SELECT revise_product_ingredients('40000000-0000-0000-0000-000000000001', ARRAY['40000000-0000-0000-0000-000000000101']::uuid[])$$, 'same formula succeeds');

SELECT is((SELECT count(*)::int FROM curator_audit WHERE entity_id='40000000-0000-0000-0000-000000000001' AND action='revise_ingredients'), 1, 'same formula does not add audit');

SELECT is((SELECT published FROM products WHERE id='40000000-0000-0000-0000-000000000001'), false, 'legacy revision stays hidden');

SELECT lives_ok($$SELECT republish_product('40000000-0000-0000-0000-000000000001', ' Corrected label ', 'Reviewer')$$, 'republish legacy product');

SELECT ok((SELECT published AND unpublished_reason IS NULL AND unpublished_at IS NULL FROM products WHERE id='40000000-0000-0000-0000-000000000001'), 'republish clears pull back fields');

SELECT ok((SELECT actor='Reviewer' AND reason='Corrected label' AND before->'published'='false'::jsonb AND after=jsonb_build_object('published', true, 'unpublished_reason', NULL, 'unpublished_at', NULL) FROM curator_audit WHERE entity_id='40000000-0000-0000-0000-000000000001' AND action='republish'), 'republish snapshot');

SELECT lives_ok($$SELECT republish_product('40000000-0000-0000-0000-000000000001', 'Corrected label')$$, 'repeated republish');

SELECT is((SELECT count(*)::int FROM curator_audit WHERE entity_id='40000000-0000-0000-0000-000000000001' AND action='republish'), 1, 'repeat republish audit unchanged');

SELECT throws_ok($$SELECT update_product_details('40000000-0000-0000-0000-000000000999', 'Name', '40000000-0000-0000-0000-000000000301', NULL)$$, 'P0001', 'product 40000000-0000-0000-0000-000000000999 not found');

SELECT throws_ok($$SELECT update_product_details('40000000-0000-0000-0000-000000000001', '  ', '40000000-0000-0000-0000-000000000301', NULL)$$, 'P0001', 'product name must not be blank');

SELECT throws_ok($$SELECT update_product_details('40000000-0000-0000-0000-000000000001', 'Name', '40000000-0000-0000-0000-000000000999', NULL)$$, 'P0001', 'brand 40000000-0000-0000-0000-000000000999 not found');

SELECT throws_ok($$SELECT update_product_details('40000000-0000-0000-0000-000000000001', 'occupied NAME', '40000000-0000-0000-0000-000000000302', NULL)$$, 'P0001', 'another product already has this brand and name');

SELECT lives_ok($$SELECT update_product_details('40000000-0000-0000-0000-000000000001', ' Renamed ', '40000000-0000-0000-0000-000000000302', ' Description ', 'Reviewer')$$, 'update all details with occupied base slug');

SELECT ok((SELECT name='Renamed' AND brand_id='40000000-0000-0000-0000-000000000302' AND short_description='Description' AND slug='other-phase-brand-renamed-40000000' FROM products WHERE id='40000000-0000-0000-0000-000000000001'), 'updated fields and suffix slug');

SELECT ok((SELECT actor='Reviewer' AND before=jsonb_build_object('name', 'Phase product', 'brand_id', '40000000-0000-0000-0000-000000000301'::uuid, 'slug', 'original-phase-slug', 'short_description', NULL) AND after=jsonb_build_object('name', 'Renamed', 'brand_id', '40000000-0000-0000-0000-000000000302'::uuid, 'slug', 'other-phase-brand-renamed-40000000', 'short_description', 'Description') FROM curator_audit WHERE entity_id='40000000-0000-0000-0000-000000000001' AND action='update_details'), 'detail snapshots');

SELECT lives_ok($$SELECT update_product_details('40000000-0000-0000-0000-000000000001', 'Renamed', '40000000-0000-0000-0000-000000000302', 'Description')$$, 'identical details succeed');

SELECT is((SELECT count(*)::int FROM curator_audit WHERE entity_id='40000000-0000-0000-0000-000000000001' AND action='update_details'), 1, 'identical details do not audit');

SELECT lives_ok($$SELECT update_product_details('40000000-0000-0000-0000-000000000001', 'Renamed', '40000000-0000-0000-0000-000000000302', '   ')$$, 'blank description becomes null');

SELECT ok((SELECT short_description IS NULL AND slug='other-phase-brand-renamed-40000000' FROM products WHERE id='40000000-0000-0000-0000-000000000001'), 'description keeps existing slug');

SELECT lives_ok($$SELECT update_product_details('40000000-0000-0000-0000-000000000001', 'Fresh name', '40000000-0000-0000-0000-000000000302', NULL)$$, 'rename with available slug');

SELECT is((SELECT slug FROM products WHERE id='40000000-0000-0000-0000-000000000001'), 'other-phase-brand-fresh-name', 'short human readable slug preferred');

SELECT lives_ok($$SELECT update_product_details('40000000-0000-0000-0000-000000000001', 'Fresh name', '40000000-0000-0000-0000-000000000301', NULL)$$, 'brand change regenerates slug');

SELECT is((SELECT slug FROM products WHERE id='40000000-0000-0000-0000-000000000001'), 'phase-brand-fresh-name', 'brand used in slug');

RESET ROLE;

SELECT throws_ok($$INSERT INTO products(name,slug,brand_id) VALUES ('FRESH NAME','unique-test-slug','40000000-0000-0000-0000-000000000301')$$, '23505', 'duplicate key value violates unique constraint "products_brand_id_lower_name_key"');

SELECT throws_ok($$UPDATE products SET name='fresh NAME',brand_id='40000000-0000-0000-0000-000000000301' WHERE id='40000000-0000-0000-0000-000000000002'$$, '23505', 'duplicate key value violates unique constraint "products_brand_id_lower_name_key"');

UPDATE products SET slug='other-phase-brand-collision' WHERE id='40000000-0000-0000-0000-000000000002';

INSERT INTO products(name,slug,brand_id) VALUES ('Collision holder','other-phase-brand-collision-40000000','40000000-0000-0000-0000-000000000302');

SELECT lives_ok($$SELECT update_product_details('40000000-0000-0000-0000-000000000001', 'Collision', '40000000-0000-0000-0000-000000000302', NULL)$$, 'collisions extend the id suffix');

SELECT is((SELECT slug FROM products WHERE id='40000000-0000-0000-0000-000000000001'), 'other-phase-brand-collision-40000000-000', 'extended id suffix is unique');

SELECT * FROM finish();

ROLLBACK;
