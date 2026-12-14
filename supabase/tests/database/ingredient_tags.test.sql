BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT no_plan();
CREATE FUNCTION pg_temp.last_audit(p_entity UUID, p_action TEXT) RETURNS UUID LANGUAGE sql AS $$
  SELECT id FROM curator_audit WHERE entity_id = p_entity AND action = p_action ORDER BY seq DESC LIMIT 1;
$$;
CREATE FUNCTION pg_temp.visible_tags(p_role TEXT, p_ingredient UUID) RETURNS TEXT[] LANGUAGE plpgsql AS $$
DECLARE v_tags TEXT[];
BEGIN
  EXECUTE format('SET LOCAL ROLE %I', p_role);
  PERFORM set_config('request.jwt.claim.sub', CASE WHEN p_role = 'authenticated' THEN '65000000-0000-0000-0000-000000000999' ELSE '' END, true);
  SELECT coalesce(array_agg(tag ORDER BY tag), '{}') INTO v_tags FROM ingredient_tags WHERE ingredient_id = p_ingredient;
  RESET ROLE;
  PERFORM set_config('request.jwt.claim.sub', '', true);
  RETURN v_tags;
END;
$$;

INSERT INTO ingredients(id, inci_name, slug) VALUES
  ('65000000-0000-0000-0000-000000000101', 'Zztags Linalool', 'zztags-linalool'),
  ('65000000-0000-0000-0000-000000000102', 'Zztags Glycerin', 'zztags-glycerin'),
  ('65000000-0000-0000-0000-000000000103', 'Zztags Retired', 'zztags-retired'),
  ('65000000-0000-0000-0000-000000000104', 'Zztags Aqua', 'zztags-aqua'),
  ('65000000-0000-0000-0000-000000000105', 'Zztags Unused Allergen', 'zztags-unused-allergen');
INSERT INTO ingredient_aliases(ingredient_id, alias) VALUES ('65000000-0000-0000-0000-000000000105', 'Zztags Alias Allergen');
INSERT INTO brands(id, name, slug) VALUES ('65000000-0000-0000-0000-000000000301', 'Zztags brand', 'zztags-brand');
INSERT INTO products(id, name, slug, brand_id, published) VALUES
  ('65000000-0000-0000-0000-000000000001', 'Zztags product one', 'zztags-product-1', '65000000-0000-0000-0000-000000000301', true),
  ('65000000-0000-0000-0000-000000000002', 'Zztags product two', 'zztags-product-2', '65000000-0000-0000-0000-000000000301', true),
  ('65000000-0000-0000-0000-000000000003', 'Zztags product hidden', 'zztags-product-3', '65000000-0000-0000-0000-000000000301', false);
INSERT INTO product_ingredients(product_id, ingredient_id, position) VALUES
  ('65000000-0000-0000-0000-000000000001', '65000000-0000-0000-0000-000000000104', 1),
  ('65000000-0000-0000-0000-000000000001', '65000000-0000-0000-0000-000000000102', 2),
  ('65000000-0000-0000-0000-000000000002', '65000000-0000-0000-0000-000000000104', 1),
  ('65000000-0000-0000-0000-000000000003', '65000000-0000-0000-0000-000000000101', 1),
  ('65000000-0000-0000-0000-000000000002', '65000000-0000-0000-0000-000000000103', 2);
UPDATE ingredients SET retired = true WHERE id = '65000000-0000-0000-0000-000000000103';

SELECT results_eq($$SELECT slug, kind, sort_order FROM ingredient_tag_catalog ORDER BY sort_order$$,
  $$VALUES ('fragrance', 'watch', 10), ('fragrance_allergen', 'watch', 20), ('essential_oil', 'watch', 30), ('drying_alcohol', 'watch', 40),
    ('sensitizing_preservative', 'watch', 50), ('pore_clogging', 'watch', 60), ('exfoliating_acid', 'active', 70), ('retinoid', 'active', 80),
    ('brightening', 'active', 90), ('hydrating', 'active', 100)$$, 'catalog is seeded in prompt order');
SELECT ok(bool_and(requires_citation = (slug = 'pore_clogging')) AND bool_and(active), 'only pore_clogging requires a citation and every seeded tag is active') FROM ingredient_tag_catalog;
SELECT results_eq($$SELECT caution_for_skin_types, caution_for_concerns, caution_if_sensitive FROM ingredient_tag_catalog WHERE slug = 'pore_clogging'$$,
  $$VALUES (ARRAY['oily'], ARRAY['acne', 'clogged_pores'], false)$$, 'pore_clogging cautions oily and acne-prone skin');
SELECT throws_ok($$INSERT INTO ingredient_tag_catalog(slug, label, kind, description, sort_order, good_for_concerns) VALUES ('zz_bad', 'Bad', 'active', 'Bad', 1, '{sunburn}')$$,
  '23514', NULL, 'catalog concerns are limited to known codes');
SELECT throws_ok($$INSERT INTO ingredient_tag_catalog(slug, label, kind, description, sort_order) VALUES ('zz_bad', 'Bad', 'neutral', 'Bad', 1)$$,
  '23514', NULL, 'catalog kind is watch or active');

SELECT ok(NOT has_function_privilege('anon', f, 'EXECUTE'), 'anon cannot execute ' || f) FROM unnest(ARRAY[
  'upsert_ingredient_tag(UUID,TEXT,JSONB,TEXT)', 'publish_ingredient_tag(UUID,TEXT,TEXT)', 'unpublish_ingredient_tag(UUID,TEXT,TEXT)',
  'remove_ingredient_tag(UUID,TEXT,TEXT)', 'save_ingredient_tag_catalog_entry(TEXT,TEXT,TEXT,TEXT,TEXT[],TEXT[],TEXT[],TEXT[],BOOLEAN,BOOLEAN,INTEGER,BOOLEAN,TEXT)',
  'ingredient_tag_candidates(INTEGER,TEXT[])', 'ingredient_tag_review_candidates()', 'propose_ingredient_tags(TEXT,JSONB)', 'publish_import_ingredient_tags(JSONB)', 'restore_ingredient_tag(UUID,TEXT,JSONB)',
  'ai_publish_ingredient_tag(UUID,TEXT)', 'ai_reject_ingredient_tag(UUID,TEXT)']) f;
SELECT ok(NOT has_function_privilege('authenticated', f, 'EXECUTE'), 'authenticated cannot execute ' || f) FROM unnest(ARRAY[
  'ingredient_tag_candidates(INTEGER,TEXT[])', 'ingredient_tag_review_candidates()', 'propose_ingredient_tags(TEXT,JSONB)', 'publish_import_ingredient_tags(JSONB)', 'restore_ingredient_tag(UUID,TEXT,JSONB)',
  'audit_ingredient_tag(UUID,TEXT,TEXT,TEXT,JSONB)', 'ingredient_tag_matches(UUID,TEXT,JSONB)', 'mark_ingredient_tag_published(UUID,TEXT,TEXT,TEXT)',
  'lock_ai_reviewable_tag(UUID,TEXT)', 'ai_publish_ingredient_tag(UUID,TEXT)', 'ai_reject_ingredient_tag(UUID,TEXT)']) f;
SELECT ok(has_function_privilege('service_role', f, 'EXECUTE') AND (SELECT prosecdef AND proconfig = ARRAY['search_path=public'] FROM pg_proc WHERE oid = f::regprocedure),
  'service can execute definer-bounded ' || f) FROM unnest(ARRAY[
  'upsert_ingredient_tag(UUID,TEXT,JSONB,TEXT)', 'publish_ingredient_tag(UUID,TEXT,TEXT)', 'unpublish_ingredient_tag(UUID,TEXT,TEXT)',
  'remove_ingredient_tag(UUID,TEXT,TEXT)', 'save_ingredient_tag_catalog_entry(TEXT,TEXT,TEXT,TEXT,TEXT[],TEXT[],TEXT[],TEXT[],BOOLEAN,BOOLEAN,INTEGER,BOOLEAN,TEXT)',
  'ingredient_tag_candidates(INTEGER,TEXT[])', 'ingredient_tag_review_candidates()', 'propose_ingredient_tags(TEXT,JSONB)', 'publish_import_ingredient_tags(JSONB)', 'ai_publish_ingredient_tag(UUID,TEXT)', 'ai_reject_ingredient_tag(UUID,TEXT)']) f;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '65000000-0000-0000-0000-000000000999', true);
SELECT ok(NOT is_curator(), 'app users are never curators');
SELECT throws_ok($$SELECT upsert_ingredient_tag('65000000-0000-0000-0000-000000000101', 'fragrance_allergen', '{"name":"EU"}', 'App user')$$,
  'P0001', 'not authorized: curator role required', 'app users cannot draft tags');
SELECT throws_ok($$SELECT publish_ingredient_tag('65000000-0000-0000-0000-000000000101', 'fragrance_allergen', 'App user')$$,
  'P0001', 'not authorized: curator role required', 'app users cannot publish tags');
SELECT throws_ok($$SELECT unpublish_ingredient_tag('65000000-0000-0000-0000-000000000101', 'fragrance_allergen', 'App user')$$,
  'P0001', 'not authorized: curator role required', 'app users cannot unpublish tags');
SELECT throws_ok($$SELECT remove_ingredient_tag('65000000-0000-0000-0000-000000000101', 'fragrance_allergen', 'App user')$$,
  'P0001', 'not authorized: curator role required', 'app users cannot remove tags');
SELECT throws_ok($$SELECT save_ingredient_tag_catalog_entry('zz_app', 'App', 'active', 'App tag', '{}', '{}', '{}', '{}', false, true, 500, true, 'App user')$$,
  'P0001', 'not authorized: curator role required', 'app users cannot edit the catalog');
SELECT throws_ok($$SELECT propose_ingredient_tags('import', '[]')$$, '42501', NULL, 'app users cannot propose tags');
SELECT throws_ok($$INSERT INTO ingredient_tags(ingredient_id, tag, origin) VALUES ('65000000-0000-0000-0000-000000000101', 'fragrance', 'curator')$$,
  '42501', NULL, 'app users cannot write tags directly');
SELECT throws_ok($$UPDATE ingredient_tag_catalog SET active = false$$, '42501', NULL, 'app users cannot write the catalog directly');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '', true);
SET LOCAL ROLE anon;
SELECT throws_ok($$INSERT INTO ingredient_tags(ingredient_id, tag, origin) VALUES ('65000000-0000-0000-0000-000000000101', 'fragrance', 'curator')$$,
  '42501', NULL, 'anon cannot write tags directly');
SELECT is((SELECT count(*) FROM ingredient_tag_catalog), 10::BIGINT, 'anon reads the active catalog');
RESET ROLE;
SELECT is((SELECT count(*) FROM ingredient_tags WHERE ingredient_id = '65000000-0000-0000-0000-000000000101'), 0::BIGINT, 'refused calls wrote nothing');

SELECT throws_ok($$SELECT upsert_ingredient_tag('65000000-0000-0000-0000-000000000101', 'not_a_tag', NULL, 'Reviewer')$$,
  'P0001', 'unknown or inactive tag not_a_tag', 'tags must come from the catalog');
SELECT throws_ok($$SELECT upsert_ingredient_tag('65000000-0000-0000-0000-000000000101', 'fragrance', '{"name":"EU","page":"3"}', 'Reviewer')$$,
  'P0001', 'tag source accepts only name, url and reference', 'sources reject unknown keys');
SELECT throws_ok($$SELECT upsert_ingredient_tag('65000000-0000-0000-0000-000000000103', 'fragrance', NULL, 'Reviewer')$$,
  'P0001', 'retired ingredients cannot be tagged', 'retired ingredients cannot be tagged');

SELECT lives_ok($$SELECT upsert_ingredient_tag('65000000-0000-0000-0000-000000000101', ' fragrance_allergen ', NULL, 'Reviewer')$$, 'curator drafts a tag without a source');
SELECT results_eq($$SELECT tag, source, origin, review_status, reviewed_by FROM ingredient_tags WHERE ingredient_id = '65000000-0000-0000-0000-000000000101'$$,
  $$VALUES ('fragrance_allergen', NULL::JSONB, 'curator', 'draft', NULL::TEXT)$$, 'draft stored');
SELECT throws_ok($$SELECT publish_ingredient_tag('65000000-0000-0000-0000-000000000101', 'fragrance_allergen', 'Reviewer')$$,
  'P0001', 'add a source name before publishing the fragrance_allergen tag', 'publish refused without a source');
SELECT lives_ok($$SELECT upsert_ingredient_tag('65000000-0000-0000-0000-000000000101', 'fragrance_allergen', '{"name":"  ","url":" "}', 'Reviewer')$$, 'blank source fields are dropped');
SELECT is((SELECT source FROM ingredient_tags WHERE ingredient_id = '65000000-0000-0000-0000-000000000101'), NULL::JSONB, 'blank source stored as no source');
SELECT throws_ok($$SELECT publish_ingredient_tag('65000000-0000-0000-0000-000000000101', 'fragrance_allergen', 'Reviewer')$$,
  'P0001', 'add a source name before publishing the fragrance_allergen tag', 'publish refused with a blank source');
SELECT lives_ok($$SELECT upsert_ingredient_tag('65000000-0000-0000-0000-000000000101', 'fragrance_allergen', '{"name":" EU 2023/1545 Annex III "}', 'Reviewer')$$, 'curator names a source');
SELECT lives_ok($$SELECT upsert_ingredient_tag('65000000-0000-0000-0000-000000000101', 'fragrance_allergen', '{"name":"EU 2023/1545 Annex III","url":"https://eur-lex.europa.eu/eli/reg/2023/1545/oj"}', 'Reviewer')$$, 'curator cites the source');
SELECT is(pg_temp.visible_tags('anon', '65000000-0000-0000-0000-000000000101'), '{}'::TEXT[], 'drafts are invisible to anon');
SELECT is(pg_temp.visible_tags('authenticated', '65000000-0000-0000-0000-000000000101'), '{}'::TEXT[], 'drafts are invisible to app users');
SELECT lives_ok($$SELECT publish_ingredient_tag('65000000-0000-0000-0000-000000000101', 'fragrance_allergen', 'Reviewer')$$, 'publish cited tag');
SELECT results_eq($$SELECT review_status, reviewed_by, reviewed_at IS NOT NULL FROM ingredient_tags WHERE ingredient_id = '65000000-0000-0000-0000-000000000101'$$,
  $$VALUES ('published', 'Reviewer', true)$$, 'publish records the reviewer');
SELECT is(pg_temp.visible_tags('anon', '65000000-0000-0000-0000-000000000101'), ARRAY['fragrance_allergen'], 'published tags are visible to anon');
SELECT is(pg_temp.visible_tags('authenticated', '65000000-0000-0000-0000-000000000101'), ARRAY['fragrance_allergen'], 'published tags are visible to app users');
SELECT throws_ok($$SELECT remove_ingredient_tag('65000000-0000-0000-0000-000000000101', 'fragrance_allergen', 'Reviewer')$$,
  'P0001', 'unpublish the fragrance_allergen tag before removing it', 'published tags cannot be removed');
SELECT throws_ok($$UPDATE ingredient_tags SET reviewed_at = NULL WHERE ingredient_id = '65000000-0000-0000-0000-000000000101'$$,
  '23514', NULL, 'published rows must record their review');

UPDATE ingredient_tag_catalog SET active = false WHERE slug = 'fragrance_allergen';
SELECT is(pg_temp.visible_tags('anon', '65000000-0000-0000-0000-000000000101'), '{}'::TEXT[], 'inactive catalog tags are hidden from anon');
SELECT is(pg_temp.visible_tags('authenticated', '65000000-0000-0000-0000-000000000101'), '{}'::TEXT[], 'inactive catalog tags are hidden from app users');
UPDATE ingredient_tag_catalog SET active = true WHERE slug = 'fragrance_allergen';
UPDATE ingredients SET retired = true WHERE id = '65000000-0000-0000-0000-000000000101';
SELECT is(pg_temp.visible_tags('anon', '65000000-0000-0000-0000-000000000101'), '{}'::TEXT[], 'tags of retired ingredients are hidden');
UPDATE ingredients SET retired = false WHERE id = '65000000-0000-0000-0000-000000000101';

SELECT results_eq($$SELECT action, actor, before->>'review_status', after->>'review_status' FROM curator_audit
    WHERE entity_type = 'ingredient' AND entity_id = '65000000-0000-0000-0000-000000000101' ORDER BY seq$$,
  $$VALUES ('upsert_tag', 'Reviewer', NULL, 'draft'), ('upsert_tag', 'Reviewer', 'draft', 'draft'), ('upsert_tag', 'Reviewer', 'draft', 'draft'),
    ('publish_tag', 'Reviewer', 'draft', 'published')$$, 'every tag edit is audited on the ingredient');
SELECT lives_ok($$SELECT upsert_ingredient_tag('65000000-0000-0000-0000-000000000101', 'fragrance_allergen', '{"name":"EU 2023/1545 Annex III","url":"https://eur-lex.europa.eu/eli/reg/2023/1545/oj"}', 'Reviewer')$$, 'resubmitting a published tag');
SELECT results_eq($$SELECT review_status, reviewed_by FROM ingredient_tags WHERE ingredient_id = '65000000-0000-0000-0000-000000000101'$$,
  $$VALUES ('draft', NULL::TEXT)$$, 'editing a published tag resets it to draft');
SELECT is(preview_curator_undo(ARRAY[pg_temp.last_audit('65000000-0000-0000-0000-000000000101', 'upsert_tag')])->0->>'error', NULL, 'tag edit can be undone');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('65000000-0000-0000-0000-000000000101', 'upsert_tag'), 'Reviewer', 'Keep the tag published')$$, 'undo the reset to draft');
SELECT results_eq($$SELECT review_status, reviewed_by FROM ingredient_tags WHERE ingredient_id = '65000000-0000-0000-0000-000000000101'$$,
  $$VALUES ('published', 'Reviewer')$$, 'undo restores the published tag');
SELECT lives_ok($$SELECT unpublish_ingredient_tag('65000000-0000-0000-0000-000000000101', 'fragrance_allergen', 'Reviewer')$$, 'unpublish tag');
SELECT results_eq($$SELECT review_status, reviewed_by, reviewed_at FROM ingredient_tags WHERE ingredient_id = '65000000-0000-0000-0000-000000000101'$$,
  $$VALUES ('draft', NULL::TEXT, NULL::TIMESTAMPTZ)$$, 'unpublish returns the tag to draft');
SELECT is(pg_temp.visible_tags('anon', '65000000-0000-0000-0000-000000000101'), '{}'::TEXT[], 'unpublished tags are hidden');
SELECT lives_ok($$SELECT remove_ingredient_tag('65000000-0000-0000-0000-000000000101', 'fragrance_allergen', 'Reviewer')$$, 'remove the draft');
SELECT is((SELECT count(*) FROM ingredient_tags WHERE ingredient_id = '65000000-0000-0000-0000-000000000101'), 0::BIGINT, 'draft removed');
SELECT is(preview_curator_undo(ARRAY[pg_temp.last_audit('65000000-0000-0000-0000-000000000101', 'unpublish_tag')])->0->>'error',
  'A later change to this ingredient is in the way. Undo the newer change first.', 'a newer tag edit blocks undo');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('65000000-0000-0000-0000-000000000101', 'remove_tag'), 'Reviewer', 'Removed the wrong tag')$$, 'undo the removal');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('65000000-0000-0000-0000-000000000101', 'unpublish_tag'), 'Reviewer', 'Unpublished too early')$$, 'undo the unpublish');
SELECT results_eq($$SELECT id = (SELECT (before->>'id')::UUID FROM curator_audit WHERE id = pg_temp.last_audit('65000000-0000-0000-0000-000000000101', 'remove_tag')),
    review_status, reviewed_by, source->>'url' FROM ingredient_tags WHERE ingredient_id = '65000000-0000-0000-0000-000000000101'$$,
  $$VALUES (true, 'published', 'Reviewer', 'https://eur-lex.europa.eu/eli/reg/2023/1545/oj')$$, 'chained undo restores the same published row');
SELECT is(pg_temp.visible_tags('anon', '65000000-0000-0000-0000-000000000101'), ARRAY['fragrance_allergen'], 'restored tag is visible again');
UPDATE ingredient_tags SET source = '{"name":"Edited outside the audit","url":"https://example.test"}' WHERE ingredient_id = '65000000-0000-0000-0000-000000000101';
SELECT is(preview_curator_undo(ARRAY[pg_temp.last_audit('65000000-0000-0000-0000-000000000101', 'publish_tag')])->0->>'error',
  'A later change to this ingredient is in the way: the fragrance_allergen tag differs from this entry.', 'expected-state guard refuses unaudited tag changes');

SELECT upsert_ingredient_tag('65000000-0000-0000-0000-000000000102', 'hydrating', '{"name":"CosIng","reference":"Glycerin"}', 'Reviewer');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('65000000-0000-0000-0000-000000000102', 'upsert_tag'), 'Reviewer', 'Drafted on the wrong ingredient')$$, 'undo a new draft');
SELECT is((SELECT count(*) FROM ingredient_tags WHERE ingredient_id = '65000000-0000-0000-0000-000000000102'), 0::BIGINT, 'undoing a new draft removes it');

SELECT is(propose_ingredient_tags('import', jsonb_build_array(
    jsonb_build_object('ingredient_id', '65000000-0000-0000-0000-000000000101', 'tag', 'fragrance_allergen', 'source', jsonb_build_object('name', 'Import citation', 'url', 'https://example.test')),
    jsonb_build_object('ingredient_id', '65000000-0000-0000-0000-000000000102', 'tag', 'hydrating', 'source', jsonb_build_object('name', 'Import citation')),
    jsonb_build_object('ingredient_id', '65000000-0000-0000-0000-000000000102', 'tag', 'hydrating', 'source', jsonb_build_object('name', 'Import citation'))
  )), 1, 'import inserts only missing tags, once');
SELECT is(propose_ingredient_tags('llm', jsonb_build_array(
    jsonb_build_object('ingredient_id', '65000000-0000-0000-0000-000000000102', 'tag', 'hydrating', 'source', jsonb_build_object('name', 'LLM')))), 0, 'machine proposals never overwrite existing drafts');
SELECT results_eq($$SELECT tag, origin, review_status, source->>'name' FROM ingredient_tags WHERE ingredient_id IN ('65000000-0000-0000-0000-000000000101', '65000000-0000-0000-0000-000000000102') ORDER BY tag$$,
  $$VALUES ('fragrance_allergen', 'curator', 'published', 'Edited outside the audit'), ('hydrating', 'import', 'draft', 'Import citation')$$, 'published and curator rows are untouched');
SELECT throws_ok($$SELECT propose_ingredient_tags('curator', '[]')$$, 'P0001', 'proposed tags must come from import or llm', 'machine proposals cannot claim curator origin');
SELECT throws_ok($$SELECT propose_ingredient_tags('llm', '[{"ingredient_id":"65000000-0000-0000-0000-000000000102","tag":"brightening","source":{"name":" "}}]')$$,
  'P0001', 'proposed tags must name their source', 'machine proposals need a source');
SELECT throws_ok($$SELECT propose_ingredient_tags('llm', '[{"ingredient_id":"65000000-0000-0000-0000-000000000103","tag":"brightening","source":{"name":"x"}}]')$$,
  'P0001', 'proposed tags must reference active ingredients', 'machine proposals skip retired ingredients');
SELECT throws_ok($$SELECT propose_ingredient_tags('llm', '[{"ingredient_id":"65000000-0000-0000-0000-000000000102","tag":"zz_unknown","source":{"name":"x"}}]')$$,
  'P0001', 'proposed tags must use active catalog tags', 'machine proposals use the catalog');

SELECT is(jsonb_path_query_array(ingredient_tag_candidates(1, ARRAY['Zztags Linalool', 'ZZTAGS ALIAS ALLERGEN', 'Zztags Retired']), '$[*].inci_name'),
  '["Zztags Aqua", "Zztags Linalool", "Zztags Unused Allergen"]', 'candidates are top-N by published use plus every name-list match');
SELECT results_eq($$SELECT c->>'inci_name', (c->>'product_count')::INT, c->'matched_names', c->'aliases' FROM jsonb_array_elements(ingredient_tag_candidates(5, ARRAY['ZZTAGS LINALOOL', 'Zztags Alias Allergen'])) c$$,
  $$VALUES ('Zztags Aqua', 2, '[]'::JSONB, '[]'::JSONB), ('Zztags Glycerin', 1, '[]', '[]'), ('Zztags Linalool', 0, '["ZZTAGS LINALOOL"]', '[]'),
    ('Zztags Unused Allergen', 0, '["Zztags Alias Allergen"]', '["Zztags Alias Allergen"]')$$, 'unpublished products and retired ingredients do not count');
INSERT INTO ingredients(id, inci_name, slug) VALUES
  ('65000000-0000-0000-0000-000000000106', 'Zztags Cetyl Alcohol', 'zztags-cetyl-alcohol'),
  ('65000000-0000-0000-0000-000000000107', 'Zztags Parfum (Fragrance)', 'zztags-parfum-fragrance');
INSERT INTO ingredient_aliases(ingredient_id, alias) VALUES ('65000000-0000-0000-0000-000000000107', 'Zztags Aroma');
SELECT results_eq($$SELECT c->>'inci_name', c->'matched_names' FROM jsonb_array_elements(ingredient_tag_candidates(0,
    ARRAY['Zztags Alcohol', 'Zztags Aroma', 'Zztags Parfum / Fragrance', 'ZZTAGS PARFUM (FRAGRANCE)'])) c$$,
  $$VALUES ('Zztags Parfum (Fragrance)', '["Zztags Parfum / Fragrance", "ZZTAGS PARFUM (FRAGRANCE)", "Zztags Aroma"]'::JSONB)$$,
  'every normalized name and alias match is returned, exact matches first, and fatty alcohols never match plain alcohol');

SELECT lives_ok($$SELECT save_ingredient_tag_catalog_entry('zz_soothing', 'Soothing', 'active', 'an ingredient that calms visible redness', '{}', '{}', '{redness}', '{}', false, true, 110, true, 'Reviewer')$$,
  'curator adds a catalog tag');
SELECT results_eq($$SELECT action, after->>'description' FROM curator_audit WHERE entity_type = 'ingredient_tag' AND entity_id = (SELECT id FROM ingredient_tag_catalog WHERE slug = 'zz_soothing')$$,
  $$VALUES ('create', 'an ingredient that calms visible redness')$$, 'catalog insert is audited');
SELECT lives_ok($$SELECT upsert_ingredient_tag('65000000-0000-0000-0000-000000000102', 'zz_soothing', '{"name":"Study","reference":"doi:10.0/zz"}', 'Reviewer')$$, 'new catalog tag can be drafted');
SELECT lives_ok($$SELECT publish_ingredient_tag('65000000-0000-0000-0000-000000000102', 'zz_soothing', 'Reviewer')$$, 'new catalog tag can be published');
SELECT is(pg_temp.visible_tags('anon', '65000000-0000-0000-0000-000000000102'), ARRAY['zz_soothing'], 'new catalog tag shows after publish');
SELECT lives_ok($$SELECT save_ingredient_tag_catalog_entry('zz_soothing', 'Soothing', 'active', 'an ingredient that calms visible redness', '{}', '{}', '{redness}', '{}', false, true, 110, false, 'Reviewer')$$,
  'curator deactivates a catalog tag');
SELECT is(pg_temp.visible_tags('anon', '65000000-0000-0000-0000-000000000102'), '{}'::TEXT[], 'deactivated tag is hidden');
SELECT throws_ok($$SELECT upsert_ingredient_tag('65000000-0000-0000-0000-000000000101', 'zz_soothing', NULL, 'Reviewer')$$,
  'P0001', 'unknown or inactive tag zz_soothing', 'inactive tags cannot be drafted');
SELECT lives_ok($$SELECT undo_curator_change((SELECT id FROM curator_audit WHERE entity_type = 'ingredient_tag' AND action = 'update' ORDER BY seq DESC LIMIT 1), 'Reviewer', 'Deactivated by mistake')$$,
  'undo the catalog update');
SELECT is(pg_temp.visible_tags('anon', '65000000-0000-0000-0000-000000000102'), ARRAY['zz_soothing'], 'catalog undo reactivates the tag');
SELECT is(preview_curator_undo(ARRAY[(SELECT id FROM curator_audit WHERE entity_type = 'ingredient_tag' AND action = 'create' ORDER BY seq DESC LIMIT 1)])->0->>'error',
  'This kind of change cannot be undone.', 'catalog inserts are deactivated, not undone');
SELECT throws_ok($$DELETE FROM ingredient_tag_catalog WHERE slug = 'zz_soothing'$$, '23503', NULL, 'catalog tags in use cannot be deleted');

CREATE FUNCTION pg_temp.tag_id(p_tag TEXT) RETURNS UUID LANGUAGE sql AS $$
  SELECT id FROM ingredient_tags WHERE ingredient_id = '65000000-0000-0000-0000-000000000104' AND tag = p_tag;
$$;
SELECT is(propose_ingredient_tags('llm', '[
    {"ingredient_id":"65000000-0000-0000-0000-000000000104","tag":"retinoid","source":{"name":"Glowly curated INCI list","url":"https://ec.europa.eu/growth/tools-databases/cosing/"}},
    {"ingredient_id":"65000000-0000-0000-0000-000000000104","tag":"hydrating","source":{"name":"Uncited list"}},
    {"ingredient_id":"65000000-0000-0000-0000-000000000104","tag":"pore_clogging","source":{"name":"CosIng","url":"https://ec.europa.eu/growth/tools-databases/cosing/"}}]'),
  3, 'llm drafts for AI review');
SELECT is(propose_ingredient_tags('import', '[
    {"ingredient_id":"65000000-0000-0000-0000-000000000104","tag":"fragrance","source":{"name":"Glowly curated INCI list","url":"https://ec.europa.eu/growth/tools-databases/cosing/","reference":"Curated fragrance list: Parfum"}}]'),
  1, 'import draft excluded from AI review');
SELECT upsert_ingredient_tag('65000000-0000-0000-0000-000000000104', 'brightening', '{"name":"Curator note","reference":"p. 3"}', 'Reviewer');
SELECT results_eq($$SELECT r->>'tag', r->>'origin' FROM jsonb_array_elements(ingredient_tag_review_candidates()) r WHERE r->>'ingredient_id' = '65000000-0000-0000-0000-000000000104'$$,
  $$VALUES ('hydrating', 'llm'), ('pore_clogging', 'llm'), ('retinoid', 'llm')$$,
  'review candidates include only draft llm tags and skip import and curator drafts');

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '65000000-0000-0000-0000-000000000999', true);
SELECT throws_ok(format('SELECT ai_publish_ingredient_tag(%L, %L)', pg_temp.tag_id('retinoid'), 'Retinol is a retinoid'),
  '42501', NULL, 'app users and curators through the app cannot AI-publish');
SELECT throws_ok(format('SELECT ai_reject_ingredient_tag(%L, %L)', pg_temp.tag_id('retinoid'), 'No'),
  '42501', NULL, 'app users and curators through the app cannot AI-reject');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '', true);

SELECT throws_ok(format('SELECT ai_publish_ingredient_tag(%L, %L)', pg_temp.tag_id('pore_clogging'), 'Listed as comedogenic'),
  'P0001', 'the pore_clogging tag needs a cited comedogenicity study before publishing', 'AI publish needs a comedogenicity study for pore_clogging');
SELECT throws_ok(format('SELECT publish_ingredient_tag(%L, %L, %L)', '65000000-0000-0000-0000-000000000104', 'pore_clogging', 'Reviewer'),
  'P0001', 'the pore_clogging tag needs a cited comedogenicity study before publishing', 'curator publish needs a comedogenicity study for pore_clogging');
SELECT throws_ok(format('SELECT ai_publish_ingredient_tag(%L, %L)', pg_temp.tag_id('brightening'), 'Looks right'),
  'P0001', 'AI review only applies to import or llm drafts', 'AI review never touches curator rows');
SELECT throws_ok(format('SELECT ai_publish_ingredient_tag(%L, %L)', pg_temp.tag_id('retinoid'), '  '),
  'P0001', 'an AI review needs a rationale', 'AI review needs a rationale');
SELECT throws_ok(format('SELECT ai_reject_ingredient_tag(%L, %L)', pg_temp.tag_id('retinoid'), repeat('x', 201)),
  '23514', NULL, 'rationale is at most 200 characters');
SELECT throws_ok(format('SELECT ai_publish_ingredient_tag(%L, %L)', '65000000-0000-0000-0000-00000000dead', 'x'),
  'P0001', 'ingredient tag 65000000-0000-0000-0000-00000000dead not found', 'unknown tag ids are refused');
SELECT is((SELECT count(*) FROM ingredient_tags WHERE ingredient_id = '65000000-0000-0000-0000-000000000104' AND (review_status = 'published' OR review_note IS NOT NULL)),
  0::BIGINT, 'refused AI reviews wrote nothing');

SELECT lives_ok(format('SELECT ai_reject_ingredient_tag(%L, %L)', pg_temp.tag_id('retinoid'), ' Aqua is water, not a retinoid '), 'AI rejection is recorded');
SELECT results_eq($$SELECT review_status, reviewed_by, review_note FROM ingredient_tags WHERE id = pg_temp.tag_id('retinoid')$$,
  $$VALUES ('draft', NULL::TEXT, 'Aqua is water, not a retinoid')$$, 'rejected tag stays a draft with its rationale');
SELECT results_eq($$SELECT actor, before->>'review_note', after->>'review_note' FROM curator_audit WHERE id = pg_temp.last_audit('65000000-0000-0000-0000-000000000104', 'review_tag')$$,
  $$VALUES ('ai-review', NULL::TEXT, 'Aqua is water, not a retinoid')$$, 'AI rejection is audited');
SELECT lives_ok(format('SELECT ai_reject_ingredient_tag(%L, %L)', pg_temp.tag_id('retinoid'), 'Aqua is water, not a retinoid'), 'repeating a rejection is a no-op');
SELECT is((SELECT count(*) FROM curator_audit WHERE entity_id = '65000000-0000-0000-0000-000000000104' AND action = 'review_tag'), 1::BIGINT, 'repeated rejection is not re-audited');
SELECT is(pg_temp.visible_tags('anon', '65000000-0000-0000-0000-000000000104'), '{}'::TEXT[], 'rejected drafts stay hidden');

SELECT lives_ok(format('SELECT ai_publish_ingredient_tag(%L, %L)', pg_temp.tag_id('retinoid'), 'Listed as a retinoid in the curated INCI list'), 'AI publishes a cited draft');
SELECT results_eq($$SELECT review_status, reviewed_by, reviewed_at IS NOT NULL, review_note FROM ingredient_tags WHERE id = pg_temp.tag_id('retinoid')$$,
  $$VALUES ('published', 'ai-review', true, 'Listed as a retinoid in the curated INCI list')$$, 'AI publish records reviewer, time and rationale');
SELECT results_eq($$SELECT actor, before->>'review_status', after->>'reviewed_by', after->>'review_note' FROM curator_audit WHERE id = pg_temp.last_audit('65000000-0000-0000-0000-000000000104', 'publish_tag')$$,
  $$VALUES ('ai-review', 'draft', 'ai-review', 'Listed as a retinoid in the curated INCI list')$$, 'AI publish is audited with its rationale');
SELECT is(pg_temp.visible_tags('anon', '65000000-0000-0000-0000-000000000104'), ARRAY['retinoid'], 'AI-published tag is visible to anon');
SELECT throws_ok(format('SELECT ai_reject_ingredient_tag(%L, %L)', pg_temp.tag_id('retinoid'), 'Changed my mind'),
  'P0001', 'AI review cannot reject a published tag', 'AI review cannot reject a published tag');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('65000000-0000-0000-0000-000000000104', 'publish_tag'), 'Reviewer', 'AI approval was wrong')$$, 'curator undoes the AI publish');
SELECT results_eq($$SELECT review_status, reviewed_by, review_note FROM ingredient_tags WHERE id = pg_temp.tag_id('retinoid')$$,
  $$VALUES ('draft', NULL::TEXT, 'Aqua is water, not a retinoid')$$, 'undo restores the rejected draft');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('65000000-0000-0000-0000-000000000104', 'review_tag'), 'Reviewer', 'Clear the AI rejection')$$, 'curator undoes the AI rejection');
SELECT is((SELECT review_note FROM ingredient_tags WHERE id = pg_temp.tag_id('retinoid')), NULL::TEXT, 'undo clears the rationale');
SELECT lives_ok(format('SELECT ai_publish_ingredient_tag(%L, %L)', pg_temp.tag_id('retinoid'), 'Listed as a retinoid'), 'AI publishes again');
SELECT lives_ok($$SELECT unpublish_ingredient_tag('65000000-0000-0000-0000-000000000104', 'retinoid', 'Reviewer')$$, 'curator unpublishes the AI tag');
SELECT results_eq($$SELECT review_status, reviewed_by, review_note FROM ingredient_tags WHERE id = pg_temp.tag_id('retinoid')$$,
  $$VALUES ('draft', NULL::TEXT, NULL::TEXT)$$, 'unpublish clears the AI rationale');

SELECT lives_ok($$SELECT upsert_ingredient_tag('65000000-0000-0000-0000-000000000104', 'pore_clogging', '{"name":"Fulton 1984 comedogenicity study","reference":"J Soc Cosmet Chem 35:1"}', 'Reviewer')$$,
  'curator cites a comedogenicity study');
SELECT lives_ok($$SELECT publish_ingredient_tag('65000000-0000-0000-0000-000000000104', 'pore_clogging', 'Reviewer')$$, 'studied pore_clogging publishes');
SELECT lives_ok(format('SELECT ai_publish_ingredient_tag(%L, %L)', pg_temp.tag_id('hydrating'), 'Glycerin is a humectant'),
  'AI publishes hydrating with a name-only source');
SELECT results_eq($$SELECT review_status, reviewed_by, review_note FROM ingredient_tags WHERE id = pg_temp.tag_id('hydrating')$$,
  $$VALUES ('published', 'ai-review', 'Glycerin is a humectant')$$, 'hydrating publishes without url or reference');
SELECT is(propose_ingredient_tags('llm', '[{"ingredient_id":"65000000-0000-0000-0000-000000000102","tag":"pore_clogging","source":{"name":"Fulton 1984 comedogenicity study"}}]'),
  1, 'llm drafts uncited pore_clogging');
SELECT throws_ok(format('SELECT ai_publish_ingredient_tag(%L, %L)',
    (SELECT id FROM ingredient_tags WHERE ingredient_id = '65000000-0000-0000-0000-000000000102' AND tag = 'pore_clogging'),
    'Listed in comedogenicity study'),
  'P0001', 'the pore_clogging tag needs a cited source with a url or reference before publishing',
  'pore_clogging still requires a url or reference');

SELECT is(publish_import_ingredient_tags('[
    {"ingredient_id":"65000000-0000-0000-0000-000000000104","tag":"fragrance"},
    {"ingredient_id":"65000000-0000-0000-0000-000000000104","tag":"retinoid"},
    {"ingredient_id":"65000000-0000-0000-0000-000000000104","tag":"brightening"},
    {"ingredient_id":"65000000-0000-0000-0000-000000000104","tag":"pore_clogging"}]'),
  1, 'publish_import_ingredient_tags publishes only draft import rows');
SELECT results_eq($$SELECT review_status, reviewed_by, reviewed_at IS NOT NULL, review_note FROM ingredient_tags WHERE id = pg_temp.tag_id('fragrance')$$,
  $$VALUES ('published', 'import', true, 'Deterministic match against Glowly curated INCI list')$$, 'import publish records reviewer, time and rationale');
SELECT results_eq($$SELECT actor, before->>'review_status', after->>'reviewed_by', after->>'review_note' FROM curator_audit WHERE id = pg_temp.last_audit('65000000-0000-0000-0000-000000000104', 'publish_tag')$$,
  $$VALUES ('import', 'draft', 'import', 'Deterministic match against Glowly curated INCI list')$$, 'import publish is audited');
SELECT is(publish_import_ingredient_tags('[{"ingredient_id":"65000000-0000-0000-0000-000000000104","tag":"fragrance"}]'),
  0, 'repeating import publish is idempotent');
SELECT results_eq($$SELECT tag, origin, review_status, reviewed_by FROM ingredient_tags WHERE ingredient_id = '65000000-0000-0000-0000-000000000104' AND tag IN ('retinoid', 'brightening', 'pore_clogging') ORDER BY tag$$,
  $$VALUES ('brightening', 'curator', 'draft', NULL::TEXT), ('pore_clogging', 'curator', 'published', 'Reviewer'), ('retinoid', 'llm', 'draft', NULL::TEXT)$$,
  'import publish leaves curator, llm and published rows untouched');
SELECT lives_ok($$SELECT undo_curator_change(pg_temp.last_audit('65000000-0000-0000-0000-000000000104', 'publish_tag'), 'Reviewer', 'Undo import publish')$$, 'import publish is undoable');
SELECT results_eq($$SELECT review_status, reviewed_by, review_note FROM ingredient_tags WHERE id = pg_temp.tag_id('fragrance')$$,
  $$VALUES ('draft', NULL::TEXT, NULL::TEXT)$$, 'undoing import publish restores draft');
SELECT is(propose_ingredient_tags('import', '[
    {"ingredient_id":"65000000-0000-0000-0000-000000000105","tag":"hydrating","source":{"name":"Uncited list"}},
    {"ingredient_id":"65000000-0000-0000-0000-000000000105","tag":"pore_clogging","source":{"name":"CosIng","url":"https://ec.europa.eu/growth/tools-databases/cosing/"}}]'),
  2, 'uncited and unstudied import drafts');
SELECT is(publish_import_ingredient_tags('[{"ingredient_id":"65000000-0000-0000-0000-000000000105","tag":"hydrating"}]'),
  1, 'import publishes hydrating with a name-only source');
SELECT throws_ok($$SELECT publish_import_ingredient_tags('[{"ingredient_id":"65000000-0000-0000-0000-000000000105","tag":"pore_clogging"}]')$$,
  'P0001', 'the pore_clogging tag needs a cited comedogenicity study before publishing', 'import publish enforces comedogenicity study guard');
INSERT INTO ingredient_tags(ingredient_id, tag, source, origin) VALUES ('65000000-0000-0000-0000-000000000105', 'fragrance', NULL, 'import');
SELECT throws_ok($$SELECT publish_import_ingredient_tags('[{"ingredient_id":"65000000-0000-0000-0000-000000000105","tag":"fragrance"}]')$$,
  'P0001', 'add a source name before publishing the fragrance tag', 'import publish refuses drafts without a source');

SELECT * FROM finish();
ROLLBACK;
