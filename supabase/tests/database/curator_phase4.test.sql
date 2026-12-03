BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT no_plan();
CREATE FUNCTION pg_temp.last_audit(p_entity UUID, p_action TEXT) RETURNS UUID LANGUAGE sql AS $$
  SELECT id FROM curator_audit WHERE entity_id = p_entity AND action = p_action ORDER BY seq DESC LIMIT 1;
$$;
CREATE FUNCTION pg_temp.undo_error(p_audit UUID) RETURNS TEXT LANGUAGE sql AS $$
  SELECT preview_curator_undo(ARRAY[p_audit])->0->>'error';
$$;

INSERT INTO brands(id, name, slug) VALUES
  ('64000000-0000-0000-0000-000000000301', 'Zzphase4 brand 301', 'zzphase4-brand-301'),
  ('64000000-0000-0000-0000-000000000302', 'Zzphase4 brand 302', 'zzphase4-brand-302'),
  ('64000000-0000-0000-0000-000000000303', 'Zzphase4 brand 303', 'zzphase4-brand-303'),
  ('64000000-0000-0000-0000-000000000304', 'Zzphase4 brand 304', 'zzphase4-brand-304'),
  ('64000000-0000-0000-0000-000000000305', 'Zzphase4 brand 305', 'zzphase4-brand-305');
INSERT INTO brand_product_domains(normalized_brand_name, domain) VALUES ('ZZPHASE4 BRAND 301', 'phase4.test');
INSERT INTO ingredients(id, inci_name, slug) VALUES
  ('64000000-0000-0000-0000-000000000101', 'Zzphase4 ingredient 101', 'zzphase4-101'),
  ('64000000-0000-0000-0000-000000000102', 'Zzphase4 ingredient 102', 'zzphase4-102'),
  ('64000000-0000-0000-0000-000000000103', 'Zzphase4 ingredient 103', 'zzphase4-103'),
  ('64000000-0000-0000-0000-000000000104', 'Zzphase4 ingredient 104', 'zzphase4-104'),
  ('64000000-0000-0000-0000-000000000105', 'Zzphase4 ingredient 105', 'zzphase4-105'),
  ('64000000-0000-0000-0000-000000000106', 'Zzphase4 ingredient 106', 'zzphase4-106');
INSERT INTO ingredient_function_catalog_entries(id, slug) VALUES
  ('64000000-0000-0000-0000-000000000201', 'zzphase4_a'),
  ('64000000-0000-0000-0000-000000000202', 'zzphase4_b'),
  ('64000000-0000-0000-0000-000000000203', 'zzphase4_c'),
  ('64000000-0000-0000-0000-000000000204', 'zzphase4_d');
INSERT INTO products(id, name, slug, brand_id, published) VALUES
  ('64000000-0000-0000-0000-000000000001', 'Zzphase4 product one', 'zzphase4-product-1', '64000000-0000-0000-0000-000000000301', true),
  ('64000000-0000-0000-0000-000000000002', 'Zzphase4 product two', 'zzphase4-product-2', '64000000-0000-0000-0000-000000000301', true),
  ('64000000-0000-0000-0000-000000000003', 'Zzphase4 product three', 'zzphase4-product-3', '64000000-0000-0000-0000-000000000303', true),
  ('64000000-0000-0000-0000-000000000004', 'Zzphase4 product three', 'zzphase4-product-4', '64000000-0000-0000-0000-000000000304', true);
INSERT INTO product_ingredients(product_id, ingredient_id, position) VALUES
  ('64000000-0000-0000-0000-000000000001', '64000000-0000-0000-0000-000000000101', 1),
  ('64000000-0000-0000-0000-000000000001', '64000000-0000-0000-0000-000000000102', 2),
  ('64000000-0000-0000-0000-000000000002', '64000000-0000-0000-0000-000000000103', 1);

SELECT ok(NOT has_function_privilege('anon', f, 'EXECUTE'), 'anon cannot execute ' || f) FROM unnest(ARRAY[
  'preview_curator_undo(UUID[])', 'undo_curator_change(UUID,TEXT,TEXT)', 'preview_curator_bulk(TEXT,TEXT,UUID[],UUID,TEXT,TEXT)',
  'apply_curator_bulk(TEXT,TEXT,UUID[],UUID,TEXT,TEXT,JSONB)', 'curator_undo_plan(UUID)', 'curator_bulk_run(TEXT,TEXT,UUID[],UUID,TEXT,TEXT,JSONB)',
  'curator_row_matches(TEXT,TEXT,UUID,TEXT[],JSONB)', 'curator_restore_row(TEXT,TEXT,UUID,TEXT[],JSONB)', 'curator_rename_function_assignments(TEXT,TEXT)',
  'curator_bulk_state(TEXT,UUID)', 'curator_preview_errors(JSONB)']) f;
SELECT ok(NOT has_function_privilege('authenticated', f, 'EXECUTE'), 'authenticated cannot execute ' || f) FROM unnest(ARRAY[
  'preview_curator_undo(UUID[])', 'undo_curator_change(UUID,TEXT,TEXT)', 'preview_curator_bulk(TEXT,TEXT,UUID[],UUID,TEXT,TEXT)',
  'apply_curator_bulk(TEXT,TEXT,UUID[],UUID,TEXT,TEXT,JSONB)', 'curator_undo_plan(UUID)', 'curator_bulk_run(TEXT,TEXT,UUID[],UUID,TEXT,TEXT,JSONB)',
  'curator_row_matches(TEXT,TEXT,UUID,TEXT[],JSONB)', 'curator_restore_row(TEXT,TEXT,UUID,TEXT[],JSONB)', 'curator_rename_function_assignments(TEXT,TEXT)',
  'curator_bulk_state(TEXT,UUID)', 'curator_preview_errors(JSONB)']) f;
SELECT ok(has_function_privilege('service_role', f, 'EXECUTE') AND (SELECT prosecdef AND proconfig = ARRAY['search_path=public'] FROM pg_proc WHERE oid = f::regprocedure), 'service can execute definer-bounded ' || f) FROM unnest(ARRAY[
  'preview_curator_undo(UUID[])', 'undo_curator_change(UUID,TEXT,TEXT)', 'preview_curator_bulk(TEXT,TEXT,UUID[],UUID,TEXT,TEXT)',
  'apply_curator_bulk(TEXT,TEXT,UUID[],UUID,TEXT,TEXT,JSONB)']) f;
SELECT ok(NOT has_sequence_privilege('authenticated', 'curator_audit_seq', 'USAGE'), 'authenticated cannot use the audit sequence');
SELECT throws_ok($$INSERT INTO curator_audit(entity_type, entity_id, action, actor) VALUES ('product', '64000000-0000-0000-0000-000000000001', 'undo', 'Reviewer')$$, '23514', NULL, 'undo rows must name the undone change');
SELECT throws_ok($$INSERT INTO curator_audit(entity_type, entity_id, action, actor, undoes_id) VALUES ('product', '64000000-0000-0000-0000-000000000001', 'unpublish', 'Reviewer', gen_random_uuid())$$, '23514', NULL, 'only undo rows may name an undone change');

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '64000000-0000-0000-0000-000000000999', true);
SELECT throws_ok($$SELECT undo_curator_change(gen_random_uuid(), 'Reviewer', 'Revert a curator change')$$, '42501', NULL, 'app users cannot undo');
SELECT throws_ok($$SELECT apply_curator_bulk('product', 'unpublish', ARRAY['64000000-0000-0000-0000-000000000001'::UUID], NULL, 'Reviewer', 'Bulk pull back products', '{}')$$, '42501', NULL, 'app users cannot run bulk actions');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '', true);

SELECT unpublish_product('64000000-0000-0000-0000-000000000001', 'Wrong label photo', 'Reviewer');
SELECT is(pg_temp.undo_error(pg_temp.last_audit('64000000-0000-0000-0000-000000000001', 'unpublish')), NULL, 'pull-back can be undone');
SELECT is(preview_curator_undo(ARRAY[pg_temp.last_audit('64000000-0000-0000-0000-000000000001', 'unpublish')])->0->'changes'->0, '{"field":"published","current":false,"restored":true}', 'undo preview shows the change');
SELECT throws_ok($$SELECT undo_curator_change(pg_temp.last_audit('64000000-0000-0000-0000-000000000001', 'unpublish'), 'Reviewer', 'too short')$$, 'P0001', 'reason must be at least 10 characters', 'undo requires a reason');
SELECT throws_ok($$SELECT undo_curator_change(pg_temp.last_audit('64000000-0000-0000-0000-000000000001', 'unpublish'), ' ', 'Pulled back by mistake')$$, 'P0001', 'actor is required', 'undo requires an actor');
SELECT ok(NOT (SELECT published FROM products WHERE id = '64000000-0000-0000-0000-000000000001'), 'preview and refused undo do not write');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('64000000-0000-0000-0000-000000000001', 'unpublish'), ' Reviewer ', ' Pulled back by mistake ')$$, 'undo pull-back');
SELECT results_eq($$SELECT published, unpublished_reason, unpublished_at FROM products WHERE id = '64000000-0000-0000-0000-000000000001'$$, $$VALUES (true, NULL::TEXT, NULL::TIMESTAMPTZ)$$, 'pull-back undone');
SELECT results_eq($$SELECT actor, reason, undoes_id, before, after FROM curator_audit WHERE id = pg_temp.last_audit('64000000-0000-0000-0000-000000000001', 'undo')$$,
  $$VALUES ('Reviewer', 'Pulled back by mistake', pg_temp.last_audit('64000000-0000-0000-0000-000000000001', 'unpublish'),
    jsonb_build_object('published', false, 'unpublished_reason', 'Wrong label photo', 'unpublished_at', (SELECT after->'unpublished_at' FROM curator_audit WHERE id = pg_temp.last_audit('64000000-0000-0000-0000-000000000001', 'unpublish'))),
    '{"published":true,"unpublished_reason":null,"unpublished_at":null}'::JSONB)$$, 'undo writes an attributed audit row');
SELECT is(pg_temp.undo_error(pg_temp.last_audit('64000000-0000-0000-0000-000000000001', 'unpublish')), 'This change has already been undone.', 'cannot undo twice');
SELECT throws_ok($$SELECT undo_curator_change(pg_temp.last_audit('64000000-0000-0000-0000-000000000001', 'unpublish'), 'Reviewer', 'Pulled back by mistake')$$, 'P0001', 'This change has already been undone.', 'apply refuses a second undo');
SELECT is(pg_temp.undo_error(pg_temp.last_audit('64000000-0000-0000-0000-000000000001', 'undo')), 'An undo cannot itself be undone. Make the change again instead.', 'undo rows cannot be undone');

SELECT update_product_details('64000000-0000-0000-0000-000000000002', 'Zzphase4 product renamed', '64000000-0000-0000-0000-000000000302', 'Short copy', 'Reviewer');
SELECT update_product_details('64000000-0000-0000-0000-000000000002', 'Zzphase4 product renamed again', '64000000-0000-0000-0000-000000000302', 'Short copy', 'Reviewer');
SELECT is(pg_temp.undo_error((SELECT id FROM curator_audit WHERE entity_id = '64000000-0000-0000-0000-000000000002' AND action = 'update_details' ORDER BY seq LIMIT 1)),
  'A later change to this product is in the way. Undo the newer change first.', 'a newer edit blocks undo');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('64000000-0000-0000-0000-000000000002', 'update_details'), 'Reviewer', 'Revert second rename')$$, 'undo newest edit');
SELECT lives_ok($$SELECT undo_curator_change((SELECT id FROM curator_audit WHERE entity_id = '64000000-0000-0000-0000-000000000002' AND action = 'update_details' ORDER BY seq LIMIT 1), 'Reviewer', 'Revert first rename')$$, 'undo earlier edit once newer one is undone');
SELECT results_eq($$SELECT name, brand_id, slug, short_description FROM products WHERE id = '64000000-0000-0000-0000-000000000002'$$,
  $$VALUES ('Zzphase4 product two', '64000000-0000-0000-0000-000000000301'::UUID, 'zzphase4-product-2', NULL::TEXT)$$, 'product details restored');

SELECT update_product_details('64000000-0000-0000-0000-000000000002', 'Zzphase4 product moved', '64000000-0000-0000-0000-000000000302', NULL, 'Reviewer');
UPDATE products SET short_description = 'Edited outside the audited change' WHERE id = '64000000-0000-0000-0000-000000000002';
SELECT is(pg_temp.undo_error(pg_temp.last_audit('64000000-0000-0000-0000-000000000002', 'update_details')),
  'A later change to this product is in the way: its current values differ from this entry.', 'expected-state guard refuses unaudited later changes');
SELECT throws_ok($$SELECT undo_curator_change(pg_temp.last_audit('64000000-0000-0000-0000-000000000002', 'update_details'), 'Reviewer', 'Revert moved product')$$, 'P0001',
  'A later change to this product is in the way: its current values differ from this entry.', 'apply enforces the expected-state guard');
UPDATE products SET short_description = NULL WHERE id = '64000000-0000-0000-0000-000000000002';
UPDATE brands SET retired = true, merged_into_id = '64000000-0000-0000-0000-000000000302' WHERE id = '64000000-0000-0000-0000-000000000301';
SELECT is(pg_temp.undo_error(pg_temp.last_audit('64000000-0000-0000-0000-000000000002', 'update_details')), 'The earlier brand has since been merged or retired.', 'undo refuses to restore a merged brand');
UPDATE brands SET retired = false, merged_into_id = NULL WHERE id = '64000000-0000-0000-0000-000000000301';

SELECT revise_product_ingredients('64000000-0000-0000-0000-000000000001', ARRAY['64000000-0000-0000-0000-000000000102', '64000000-0000-0000-0000-000000000104']::UUID[], 'Reviewer');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('64000000-0000-0000-0000-000000000001', 'revise_ingredients'), 'Reviewer', 'Restore the label formula')$$, 'undo formula revision');
SELECT results_eq($$SELECT ingredient_id, position FROM product_ingredients WHERE product_id = '64000000-0000-0000-0000-000000000001' ORDER BY position$$,
  $$VALUES ('64000000-0000-0000-0000-000000000101'::UUID, 1), ('64000000-0000-0000-0000-000000000102'::UUID, 2)$$, 'formula restored without holes or duplicates');
SELECT revise_product_ingredients('64000000-0000-0000-0000-000000000001', ARRAY['64000000-0000-0000-0000-000000000104']::UUID[], 'Reviewer');
SELECT retire_ingredient('64000000-0000-0000-0000-000000000101', 'Not a real ingredient', 'Reviewer');
SELECT is(pg_temp.undo_error(pg_temp.last_audit('64000000-0000-0000-0000-000000000001', 'revise_ingredients')), 'An ingredient in the earlier formula has since been retired or merged.', 'formula undo refuses retired ingredients');

SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('64000000-0000-0000-0000-000000000101', 'retire'), 'Reviewer', 'Retired the wrong ingredient')$$, 'undo retire');
SELECT ok(NOT (SELECT retired FROM ingredients WHERE id = '64000000-0000-0000-0000-000000000101'), 'retire undone');
SELECT retire_ingredient('64000000-0000-0000-0000-000000000102', 'Duplicate spelling', 'Reviewer');
SELECT restore_ingredient('64000000-0000-0000-0000-000000000102', 'Spelling was correct', 'Reviewer');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('64000000-0000-0000-0000-000000000102', 'restore'), 'Reviewer', 'Restore was premature')$$, 'undo restore');
SELECT results_eq($$SELECT retired, retired_reason, retired_at = (SELECT (after->>'retired_at')::TIMESTAMPTZ FROM curator_audit WHERE id = pg_temp.last_audit('64000000-0000-0000-0000-000000000102', 'retire')) FROM ingredients WHERE id = '64000000-0000-0000-0000-000000000102'$$,
  $$VALUES (true, 'Duplicate spelling', true)$$, 'restore undone back to the original retirement');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('64000000-0000-0000-0000-000000000102', 'retire'), 'Reviewer', 'Never should have retired')$$, 'undo earlier retire after undoing restore');
SELECT ok(NOT (SELECT retired FROM ingredients WHERE id = '64000000-0000-0000-0000-000000000102'), 'chained undo returns to the original state');

SELECT update_ingredient_information('64000000-0000-0000-0000-000000000103', 'goodie', ARRAY['zzphase4_a'], 'Reviewer');
SELECT update_ingredient_information('64000000-0000-0000-0000-000000000103', 'wowza', ARRAY['zzphase4_a', 'zzphase4_b'], 'Reviewer');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('64000000-0000-0000-0000-000000000103', 'update_information'), 'Reviewer', 'Revert rating bump')$$, 'undo information edit');
SELECT results_eq($$SELECT rating::TEXT, functions FROM ingredient_information WHERE ingredient_id = '64000000-0000-0000-0000-000000000103'$$, $$VALUES ('goodie', ARRAY['zzphase4_a'])$$, 'information restored');
SELECT update_ingredient_information('64000000-0000-0000-0000-000000000103', 'neutral', ARRAY['zzphase4_c'], 'Reviewer');
SELECT retire_ingredient_function('zzphase4_a', 'Reviewer', 'Function retired', preview_ingredient_function('zzphase4_a', 'retire'));
SELECT is(pg_temp.undo_error(pg_temp.last_audit('64000000-0000-0000-0000-000000000103', 'update_information')), 'A function in the earlier version has since been retired.', 'information undo refuses retired functions');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('64000000-0000-0000-0000-000000000201', 'retire'), 'Reviewer', 'Function is still needed')$$, 'undo function retire');
SELECT ok(NOT (SELECT retired FROM ingredient_function_catalog_entries WHERE slug = 'zzphase4_a'), 'function restored');
SELECT is(pg_temp.undo_error(pg_temp.last_audit('64000000-0000-0000-0000-000000000103', 'update_information')), NULL, 'information undo available once the function is active again');

SELECT update_ingredient_information('64000000-0000-0000-0000-000000000104', 'goodie', ARRAY['zzphase4_c'], 'Reviewer');
SELECT rename_ingredient_function('zzphase4_c', 'zzphase4_renamed', 'Reviewer', 'Clearer function name', preview_ingredient_function('zzphase4_c', 'rename', 'zzphase4_renamed'));
SELECT is(pg_temp.undo_error(pg_temp.last_audit('64000000-0000-0000-0000-000000000104', 'update_information')), 'A later change to this ingredient is in the way: its current values differ from this entry.', 'function rename blocks stale information undo');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('64000000-0000-0000-0000-000000000203', 'rename'), 'Reviewer', 'Keep the original name')$$, 'undo function rename');
SELECT results_eq($$SELECT (SELECT slug FROM ingredient_function_catalog_entries WHERE id = '64000000-0000-0000-0000-000000000203'), (SELECT functions FROM ingredient_information WHERE ingredient_id = '64000000-0000-0000-0000-000000000104')$$,
  $$VALUES ('zzphase4_c', ARRAY['zzphase4_c'])$$, 'function rename undo carries assignments back');

SELECT update_ingredient_writeup('64000000-0000-0000-0000-000000000104', ARRAY['First fact'], 'First summary', NULL, 'Reviewer');
SELECT update_ingredient_writeup('64000000-0000-0000-0000-000000000104', ARRAY['Second fact'], 'Second summary', 'Details', 'Reviewer');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('64000000-0000-0000-0000-000000000104', 'update_writeup'), 'Reviewer', 'Second writeup was wrong')$$, 'undo writeup edit');
SELECT results_eq($$SELECT quick_facts, summary, details FROM ingredient_writeups WHERE ingredient_id = '64000000-0000-0000-0000-000000000104'$$, $$VALUES (ARRAY['First fact'], 'First summary', NULL::TEXT)$$, 'writeup restored');

SELECT rename_ingredient('64000000-0000-0000-0000-000000000105', 'Zzphase4 renamed 105', NULL, 'Reviewer', true);
SELECT is((SELECT count(*)::INT FROM ingredient_aliases WHERE ingredient_id = '64000000-0000-0000-0000-000000000105' AND alias = 'Zzphase4 ingredient 105'), 1, 'rename kept previous name as alias');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('64000000-0000-0000-0000-000000000105', 'rename'), 'Reviewer', 'Rename was a typo')$$, 'undo rename');
SELECT results_eq($$SELECT inci_name, slug, (SELECT count(*)::INT FROM ingredient_aliases WHERE ingredient_id = '64000000-0000-0000-0000-000000000105') FROM ingredients WHERE id = '64000000-0000-0000-0000-000000000105'$$,
  $$VALUES ('Zzphase4 ingredient 105', 'zzphase4-105', 0)$$, 'rename undo restores name and drops the alias it added');

SELECT add_ingredient_alias('64000000-0000-0000-0000-000000000106', 'Zzphase4 alias', 'synonym', 'en', 'Reviewer');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('64000000-0000-0000-0000-000000000106', 'add_alias'), 'Reviewer', 'Alias was not real')$$, 'undo alias add');
SELECT is((SELECT count(*)::INT FROM ingredient_aliases WHERE ingredient_id = '64000000-0000-0000-0000-000000000106'), 0, 'alias add undone');
SELECT add_ingredient_alias('64000000-0000-0000-0000-000000000106', 'Zzphase4 inci alias', 'inci', 'fr', 'Reviewer');
SELECT remove_ingredient_alias('64000000-0000-0000-0000-000000000106', 'Zzphase4 inci alias', 'fr', 'Reviewer');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('64000000-0000-0000-0000-000000000106', 'remove_alias'), 'Reviewer', 'Alias removal was wrong')$$, 'undo alias removal');
SELECT results_eq($$SELECT alias, alias_type::TEXT, language FROM ingredient_aliases WHERE ingredient_id = '64000000-0000-0000-0000-000000000106'$$, $$VALUES ('Zzphase4 inci alias', 'inci', 'fr')$$, 'alias removal undone');

SELECT update_brand('64000000-0000-0000-0000-000000000301', 'Zzphase4 brand renamed', 'zzphase4-brand-renamed', 'Reviewer', 'Brand renamed upstream');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('64000000-0000-0000-0000-000000000301', 'update'), 'Reviewer', 'Rename was premature')$$, 'undo brand edit');
SELECT results_eq($$SELECT name, slug FROM brands WHERE id = '64000000-0000-0000-0000-000000000301'$$, $$VALUES ('Zzphase4 brand 301', 'zzphase4-brand-301')$$, 'brand edit undone');
SELECT ok(EXISTS (SELECT 1 FROM brand_product_domains WHERE normalized_brand_name = 'ZZPHASE4 BRAND 301' AND domain = 'phase4.test'), 'brand domains kept');

SELECT merge_brands('64000000-0000-0000-0000-000000000302', '64000000-0000-0000-0000-000000000301', 'Reviewer', 'Duplicate brand', preview_brand_merge('64000000-0000-0000-0000-000000000302', '64000000-0000-0000-0000-000000000301'));
SELECT is(pg_temp.undo_error(pg_temp.last_audit('64000000-0000-0000-0000-000000000302', 'merge')), 'Merges cannot be undone. The survivor may have gained product lines, aliases or assignments since, and splitting them back would mean guessing. Fix the survivor by hand.', 'merge undo is refused');
SELECT is(pg_temp.undo_error(pg_temp.last_audit('64000000-0000-0000-0000-000000000301', 'merge_into')), 'Merges cannot be undone. The survivor may have gained product lines, aliases or assignments since, and splitting them back would mean guessing. Fix the survivor by hand.', 'merge survivor undo is refused');
SELECT is(pg_temp.undo_error(pg_temp.last_audit('64000000-0000-0000-0000-000000000301', 'undo')), 'An undo cannot itself be undone. Make the change again instead.', 'brand undo row not undoable');
SELECT merge_ingredients('64000000-0000-0000-0000-000000000106', '64000000-0000-0000-0000-000000000105', 'Reviewer', 'Duplicate ingredient', preview_ingredient_merge('64000000-0000-0000-0000-000000000106', '64000000-0000-0000-0000-000000000105'));
SELECT is(pg_temp.undo_error(pg_temp.last_audit('64000000-0000-0000-0000-000000000106', 'remove_alias')), 'This change has already been undone.', 'undone entries stay undone');
SELECT is(pg_temp.undo_error(pg_temp.last_audit('64000000-0000-0000-0000-000000000106', 'merge')), 'Merges cannot be undone. The survivor may have gained product lines, aliases or assignments since, and splitting them back would mean guessing. Fix the survivor by hand.', 'ingredient merge undo is refused');
SELECT is(pg_temp.undo_error(gen_random_uuid()), 'This history entry no longer exists.', 'unknown entries are refused');

SELECT is((SELECT count(*)::INT FROM jsonb_array_elements(preview_curator_bulk('product', 'unpublish', ARRAY['64000000-0000-0000-0000-000000000003', '64000000-0000-0000-0000-000000000009', '64000000-0000-0000-0000-000000000003']::UUID[], NULL, 'Reviewer', 'Bulk pull back products')->'items')), 2, 'bulk preview deduplicates the selection');
SELECT unpublish_product('64000000-0000-0000-0000-000000000004', 'Already pulled back', 'Reviewer');
CREATE TEMP TABLE bulk_preview AS SELECT preview_curator_bulk('product', 'unpublish', ARRAY['64000000-0000-0000-0000-000000000003', '64000000-0000-0000-0000-000000000004', '64000000-0000-0000-0000-000000000009', '64000000-0000-0000-0000-000000000002']::UUID[], NULL, 'Reviewer', 'Bulk pull back products') AS preview;
SELECT results_eq($$SELECT i->>'label', (i->>'ok')::BOOLEAN, i->>'error' FROM bulk_preview, jsonb_array_elements(preview->'items') i$$,
  $$VALUES ('Zzphase4 product three', true, NULL::TEXT), ('Zzphase4 product three', false, 'Already pulled back.'), ('64000000-0000-0000-0000-000000000009', false, 'Not found.'), ('Zzphase4 product moved', true, NULL)$$, 'bulk preview reports which items fail and why');
SELECT ok((SELECT published FROM products WHERE id = '64000000-0000-0000-0000-000000000003'), 'bulk preview does not write');
SELECT throws_ok($$SELECT apply_curator_bulk('product', 'unpublish', ARRAY['64000000-0000-0000-0000-000000000003']::UUID[], NULL, 'Reviewer', 'Bulk pull back products', NULL)$$, 'P0001', 'preview the bulk change first', 'bulk apply needs a preview');
UPDATE products SET short_description = 'Changed after preview' WHERE id = '64000000-0000-0000-0000-000000000002';
CREATE TEMP TABLE bulk_apply AS SELECT apply_curator_bulk('product', 'unpublish', ARRAY['64000000-0000-0000-0000-000000000003', '64000000-0000-0000-0000-000000000004', '64000000-0000-0000-0000-000000000009', '64000000-0000-0000-0000-000000000002']::UUID[], NULL, 'Reviewer', ' Bulk pull back products ', (SELECT preview->'expected' FROM bulk_preview)) AS result;
SELECT results_eq($$SELECT (i->>'ok')::BOOLEAN, i->>'error' FROM bulk_apply, jsonb_array_elements(result->'items') i$$,
  $$VALUES (true, NULL::TEXT), (false, 'Already pulled back.'), (false, 'Not found.'), (false, 'Changed since the preview. Preview again.')$$, 'bulk apply reports partial failure');
SELECT results_eq($$SELECT p.published, a.reason, a.actor FROM products p JOIN curator_audit a ON a.entity_id = p.id AND a.action = 'unpublish' WHERE p.id = '64000000-0000-0000-0000-000000000003'$$,
  $$VALUES (false, 'Bulk pull back products', 'Reviewer')$$, 'bulk success writes its own audit row');
SELECT ok((SELECT published FROM products WHERE id = '64000000-0000-0000-0000-000000000002'), 'changed item was left alone');
SELECT is(pg_temp.undo_error(pg_temp.last_audit('64000000-0000-0000-0000-000000000003', 'unpublish')), NULL, 'bulk changes can be undone one by one');

SELECT throws_ok($$SELECT preview_curator_bulk('product', 'delete', ARRAY['64000000-0000-0000-0000-000000000003']::UUID[], NULL, 'Reviewer', 'Remove these products')$$, 'P0001', 'unsupported bulk action', 'no destructive bulk actions');
SELECT throws_ok($$SELECT preview_curator_bulk('brand', 'merge', ARRAY['64000000-0000-0000-0000-000000000303']::UUID[], NULL, 'Reviewer', 'Merge duplicate brands')$$, 'P0001', 'a survivor is required for merges and only for merges', 'merge needs a survivor');
SELECT throws_ok($$SELECT preview_curator_bulk('product', 'unpublish', ARRAY[]::UUID[], NULL, 'Reviewer', 'Bulk pull back products')$$, 'P0001', 'select between 1 and 100 items', 'empty selection refused');
SELECT throws_ok($$SELECT preview_curator_bulk('product', 'unpublish', ARRAY['64000000-0000-0000-0000-000000000003']::UUID[], NULL, 'Reviewer', 'short')$$, 'P0001', 'reason must be at least 10 characters', 'bulk requires a reason');

SELECT results_eq($$SELECT i->>'label', (i->>'ok')::BOOLEAN, i->>'error', (i->>'affected')::INT FROM jsonb_array_elements(preview_curator_bulk('brand', 'merge', ARRAY['64000000-0000-0000-0000-000000000303', '64000000-0000-0000-0000-000000000304', '64000000-0000-0000-0000-000000000305', '64000000-0000-0000-0000-000000000301']::UUID[], '64000000-0000-0000-0000-000000000301', 'Reviewer', 'Merge duplicate brands')->'items') i$$,
  $$VALUES ('Zzphase4 brand 303', true, NULL::TEXT, 1), ('Zzphase4 brand 304', false, 'product name conflicts: Zzphase4 product three', NULL), ('Zzphase4 brand 305', true, NULL, 0), ('Zzphase4 brand 301', false, 'This is the survivor.', NULL)$$,
  'bulk merge preview applies items cumulatively so conflicts between selections show up');

SELECT results_eq($$SELECT (i->>'ok')::BOOLEAN, i->>'error' FROM jsonb_array_elements(apply_curator_bulk('ingredient_function', 'retire', ARRAY['64000000-0000-0000-0000-000000000202', '64000000-0000-0000-0000-000000000204']::UUID[], NULL, 'Reviewer', 'Retire unused functions',
  (preview_curator_bulk('ingredient_function', 'retire', ARRAY['64000000-0000-0000-0000-000000000202', '64000000-0000-0000-0000-000000000204']::UUID[], NULL, 'Reviewer', 'Retire unused functions')->'expected'))->'items') i$$,
  $$VALUES (true, NULL::TEXT), (true, NULL)$$, 'bulk function retire');
SELECT is((SELECT count(*)::INT FROM curator_audit WHERE entity_type = 'ingredient_function' AND action = 'retire' AND reason = 'Retire unused functions'), 2, 'each bulk item gets its own audit row');
SELECT results_eq($$SELECT (i->>'ok')::BOOLEAN, i->>'error' FROM jsonb_array_elements(preview_curator_bulk('ingredient_function', 'merge', ARRAY['64000000-0000-0000-0000-000000000203', '64000000-0000-0000-0000-000000000202']::UUID[], '64000000-0000-0000-0000-000000000201', 'Reviewer', 'Merge into survivor')->'items') i$$,
  $$VALUES (true, NULL::TEXT), (false, 'source function is retired')$$, 'bulk function merge preview reports retired sources');

SELECT results_eq($$SELECT (i->>'ok')::BOOLEAN, i->>'error' FROM jsonb_array_elements(apply_curator_bulk('ingredient', 'restore', ARRAY['64000000-0000-0000-0000-000000000106', '64000000-0000-0000-0000-000000000103']::UUID[], NULL, 'Reviewer', 'Bring ingredients back',
  (preview_curator_bulk('ingredient', 'restore', ARRAY['64000000-0000-0000-0000-000000000106', '64000000-0000-0000-0000-000000000103']::UUID[], NULL, 'Reviewer', 'Bring ingredients back')->'expected'))->'items') i$$,
  $$VALUES (false, 'Merged ingredients cannot be restored; use the survivor.'), (false, 'Already active.')$$, 'bulk restore refuses merged and active ingredients');

SELECT * FROM finish();
ROLLBACK;
