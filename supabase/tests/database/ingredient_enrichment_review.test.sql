BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT no_plan();
DELETE FROM ingredient_enrichment_queue;
INSERT INTO ingredients (id, inci_name, slug) VALUES
  ('50000000-0000-0000-0000-000000000001', 'Review Test', 'review-test');
INSERT INTO ingredient_enrichment_queue (ingredient_id, claim_id, locked_at, anthropic_batch_id, attempt_count)
VALUES ('50000000-0000-0000-0000-000000000001', '51000000-0000-0000-0000-000000000001', now(), 'batch', 2);
CREATE TEMP TABLE review_payload AS SELECT '{"rating":"goodie","functions":["humectant"],
 "quick_facts":["Retains moisture"],"summary":"A humectant.","details":"Helps retain water.",
 "confidence":0.2,"rationale":"Uncertain"}'::jsonb AS value;
SELECT review_ingredient_enrichment('50000000-0000-0000-0000-000000000001',
 '51000000-0000-0000-0000-000000000001', 'low', (SELECT value FROM review_payload));
SELECT is((SELECT proposal FROM ingredient_enrichment_queue), (SELECT value FROM review_payload), 'review stores proposal');
SELECT ok((SELECT claim_id IS NULL AND locked_at IS NULL AND anthropic_batch_id IS NULL
 AND review_reason = 'low' AND status = 'pending_human' FROM ingredient_enrichment_queue), 'review clears claim and parks row');
SELECT throws_ok($$UPDATE ingredient_enrichment_queue SET proposal = '[]'$$,
 '23514', NULL, 'proposal must be an object');
SELECT throws_ok($$SELECT publish_ingredient_enrichment_review('50000000-0000-0000-0000-000000000001', 'wowza')$$,
 'P0001', 'Cannot publish: functions, quick facts, summary, and details are required', 'incomplete publish refused');
SELECT ok((SELECT rating IS NULL FROM ingredient_information WHERE ingredient_id = '50000000-0000-0000-0000-000000000001'), 'incomplete publish rolls back fields');
SELECT is((SELECT status FROM ingredient_enrichment_queue), 'pending_human', 'failed publish remains reviewable');
SELECT throws_ok($$SELECT publish_ingredient_enrichment_review('50000000-0000-0000-0000-000000000001', p_functions => ARRAY['invented'])$$,
 'P0001', 'invalid ingredient review fields', 'unknown function refused');
SELECT throws_ok($$SELECT publish_ingredient_enrichment_review('50000000-0000-0000-0000-000000000001', p_quick_facts => ARRAY['same',' same '])$$,
 'P0001', 'invalid ingredient review fields', 'duplicate trimmed facts refused');
SELECT throws_ok($$SELECT publish_ingredient_enrichment_review('50000000-0000-0000-0000-000000000001', p_quick_facts => ARRAY[' '])$$,
 'P0001', 'invalid ingredient review fields', 'blank fact refused');
SELECT throws_ok($$SELECT publish_ingredient_enrichment_review('50000000-0000-0000-0000-000000000001', p_quick_facts => ARRAY[repeat('a',501)])$$,
 'P0001', 'invalid ingredient review fields', 'long fact refused');
SELECT throws_ok($$SELECT publish_ingredient_enrichment_review('50000000-0000-0000-0000-000000000001', p_summary => repeat('a',2001))$$,
 'P0001', 'invalid ingredient review fields', 'long summary refused');
SELECT throws_ok($$SELECT publish_ingredient_enrichment_review('50000000-0000-0000-0000-000000000001', p_details => repeat('a',10001))$$,
 'P0001', 'invalid ingredient review fields', 'long details refused');
SELECT lives_ok($$SELECT publish_ingredient_enrichment_review('50000000-0000-0000-0000-000000000001', NULL,
 ARRAY['humectant'], ARRAY['Retains moisture'], 'A humectant.', 'Helps retain water.')$$, 'complete review publishes without a rating');
SELECT ok((SELECT rating IS NULL AND functions = ARRAY['humectant'] FROM ingredient_information
 WHERE ingredient_id = '50000000-0000-0000-0000-000000000001'), 'unrated publish leaves rating NULL and writes functions');
SELECT ok((SELECT quick_facts = ARRAY['Retains moisture'] AND summary = 'A humectant.' AND details = 'Helps retain water.'
 AND editorial_metadata->>'status' = 'published' FROM ingredient_writeups
 WHERE ingredient_id = '50000000-0000-0000-0000-000000000001'), 'unrated publish writes complete published writeup');
SELECT ok((SELECT status = 'ingredient_description_filled' AND review_reason IS NULL AND claim_id IS NULL
 AND locked_at IS NULL AND anthropic_batch_id IS NULL AND attempt_count = 2 FROM ingredient_enrichment_queue), 'unrated publish completes queue without incrementing attempts');
UPDATE ingredient_enrichment_queue SET status = 'pending_human';
SELECT publish_ingredient_enrichment_review('50000000-0000-0000-0000-000000000001', 'goodie',
 ARRAY['humectant'], ARRAY['Retains moisture'], 'A humectant.', 'Helps retain water.');
SELECT is((SELECT rating::text FROM ingredient_information WHERE ingredient_id = '50000000-0000-0000-0000-000000000001'), 'goodie', 'publish writes rating');
SELECT is((SELECT functions FROM ingredient_information WHERE ingredient_id = '50000000-0000-0000-0000-000000000001'), ARRAY['humectant'], 'publish writes functions');
SELECT ok((SELECT quick_facts = ARRAY['Retains moisture'] AND summary = 'A humectant.' AND details = 'Helps retain water.' AND editorial_metadata->>'status' = 'published'
 FROM ingredient_writeups WHERE ingredient_id = '50000000-0000-0000-0000-000000000001'), 'publish writes complete published writeup');
SELECT ok((SELECT status = 'ingredient_description_filled' AND review_reason IS NULL AND claim_id IS NULL
 AND locked_at IS NULL AND anthropic_batch_id IS NULL AND attempt_count = 2 FROM ingredient_enrichment_queue), 'publish completes queue without incrementing attempts');
SELECT throws_ok($$SELECT publish_ingredient_enrichment_review('50000000-0000-0000-0000-000000000001')$$,
 'P0001', 'ingredient is not pending human review', 'publish only acts on pending reviews');
UPDATE ingredient_enrichment_queue SET status = 'pending_human';
UPDATE ingredient_writeups SET editorial_metadata = '{"status":"draft","language":"en"}' WHERE ingredient_id = '50000000-0000-0000-0000-000000000001';
SELECT publish_ingredient_enrichment_review('50000000-0000-0000-0000-000000000001', NULL, '{}', '{}', ' ', '');
SELECT ok((SELECT rating = 'goodie' AND functions = ARRAY['humectant'] FROM ingredient_information
 WHERE ingredient_id = '50000000-0000-0000-0000-000000000001'), 'empty overrides preserve information');
SELECT ok((SELECT quick_facts = ARRAY['Retains moisture'] AND summary = 'A humectant.' AND details = 'Helps retain water.'
 AND editorial_metadata = '{"status":"published","language":"en"}' FROM ingredient_writeups
 WHERE ingredient_id = '50000000-0000-0000-0000-000000000001'), 'empty overrides preserve writeup and merge metadata');
UPDATE ingredient_enrichment_queue SET status = 'pending_human';
SELECT publish_ingredient_enrichment_review('50000000-0000-0000-0000-000000000001', 'wowza', ARRAY['emollient'], ARRAY['New fact'], 'New summary', 'New details');
SELECT ok((SELECT rating = 'wowza' AND functions = ARRAY['emollient'] FROM ingredient_information WHERE ingredient_id = '50000000-0000-0000-0000-000000000001'), 'filled overrides replace existing information');
SELECT ok((SELECT quick_facts = ARRAY['New fact'] AND summary = 'New summary' AND details = 'New details' FROM ingredient_writeups WHERE ingredient_id = '50000000-0000-0000-0000-000000000001'), 'filled overrides replace existing writeup');
UPDATE ingredient_enrichment_queue SET status = 'pending_human', claim_id = gen_random_uuid(), locked_at = now(), anthropic_batch_id = 'batch';
SELECT retry_ingredient_enrichment('50000000-0000-0000-0000-000000000001');
SELECT ok((SELECT status = 'unfilled' AND attempt_count = 2 AND proposal IS NULL AND review_reason IS NULL
 AND claim_id IS NULL AND locked_at IS NULL AND anthropic_batch_id IS NULL FROM ingredient_enrichment_queue), 'retry resets all review state without incrementing attempts');
SELECT throws_ok($$SELECT retry_ingredient_enrichment('50000000-0000-0000-0000-000000000001')$$,
 'P0001', 'ingredient is not pending human review', 'retry only acts on pending reviews');
UPDATE ingredient_enrichment_queue SET claim_id = '51000000-0000-0000-0000-000000000001';
SELECT is(apply_ingredient_enrichment('50000000-0000-0000-0000-000000000001', '51000000-0000-0000-0000-000000000001',
 (SELECT value FROM review_payload)), 'pending_human', 'SQL apply parks low confidence');
SELECT is((SELECT proposal FROM ingredient_enrichment_queue), (SELECT value FROM review_payload), 'SQL low confidence stores payload');
UPDATE ingredient_enrichment_queue SET status = 'unfilled', claim_id = '51000000-0000-0000-0000-000000000001';
SELECT is(apply_ingredient_enrichment('50000000-0000-0000-0000-000000000001', '51000000-0000-0000-0000-000000000001',
 (SELECT value || '{"rating":5}' FROM review_payload)), 'pending_human', 'SQL apply parks invalid result');
SELECT is((SELECT proposal FROM ingredient_enrichment_queue), (SELECT value || '{"rating":5}' FROM review_payload), 'SQL invalid result stores payload');
UPDATE ingredient_enrichment_queue SET status = 'unfilled', claim_id = '51000000-0000-0000-0000-000000000001';
SELECT review_ingredient_enrichment('50000000-0000-0000-0000-000000000001', '51000000-0000-0000-0000-000000000001', 'invalid');
SELECT ok((SELECT proposal IS NULL FROM ingredient_enrichment_queue), 'legacy three-argument review works without proposal');
UPDATE ingredient_writeups SET editorial_metadata = '{"status":"draft"}' WHERE ingredient_id = '50000000-0000-0000-0000-000000000001';
SELECT skip_ingredient_enrichment('50000000-0000-0000-0000-000000000001');
SELECT is((SELECT editorial_metadata->>'status' FROM ingredient_writeups WHERE ingredient_id = '50000000-0000-0000-0000-000000000001'), 'draft', 'dismiss does not publish draft');
SELECT ok((SELECT status = 'skipped' AND attempt_count = 2 FROM ingredient_enrichment_queue), 'dismiss skips without incrementing attempts');
SELECT is((SELECT count(*)::int FROM claim_ingredient_enrichment(gen_random_uuid())), 0, 'skipped row cannot be claimed');
SELECT throws_ok($$SELECT skip_ingredient_enrichment('50000000-0000-0000-0000-000000000001')$$,
 'P0001', 'ingredient is not pending human review', 'dismiss only acts on pending reviews');
SELECT ok(ingredient_functions_are_valid(ingredient_function_catalog()), 'catalog is the allowlist');
SET LOCAL ROLE service_role;
SELECT lives_ok($$SELECT proposal FROM ingredient_enrichment_queue$$, 'service role can read proposals');
SELECT lives_ok($$SELECT rating, functions FROM ingredient_information$$, 'service role can read ingredient information');
SELECT lives_ok($$SELECT quick_facts, summary, details, editorial_metadata FROM ingredient_writeups$$, 'service role can read writeups');
RESET ROLE;
SET LOCAL ROLE anon;
SELECT lives_ok($$SELECT ingredient_id, status FROM ingredient_enrichment_queue$$, 'public queue columns remain readable');
SELECT throws_ok($$SELECT proposal FROM ingredient_enrichment_queue$$, '42501', NULL, 'anon cannot select proposal');
SELECT throws_ok($$SELECT * FROM ingredient_enrichment_queue$$, '42501', NULL, 'anon cannot select proposal through wildcard');
SELECT throws_ok($$SELECT publish_ingredient_enrichment_review(gen_random_uuid())$$, '42501', 'permission denied for function publish_ingredient_enrichment_review', 'anon cannot execute publish_ingredient_enrichment_review');
SELECT throws_ok($$SELECT retry_ingredient_enrichment(gen_random_uuid())$$, '42501', 'permission denied for function retry_ingredient_enrichment', 'anon cannot execute retry_ingredient_enrichment');
SELECT throws_ok($$SELECT skip_ingredient_enrichment(gen_random_uuid())$$, '42501', 'permission denied for function skip_ingredient_enrichment', 'anon cannot execute skip_ingredient_enrichment');
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '52000000-0000-0000-0000-000000000001', true);
SELECT throws_ok($$SELECT proposal FROM ingredient_enrichment_queue$$, '42501', NULL, 'authenticated cannot select proposal');
SELECT throws_ok($$SELECT publish_ingredient_enrichment_review(gen_random_uuid())$$, 'P0001', 'not authorized: curator role required', 'authenticated cannot execute publish_ingredient_enrichment_review');
SELECT throws_ok($$SELECT retry_ingredient_enrichment(gen_random_uuid())$$, 'P0001', 'not authorized: curator role required', 'authenticated cannot execute retry_ingredient_enrichment');
SELECT throws_ok($$SELECT skip_ingredient_enrichment(gen_random_uuid())$$, 'P0001', 'not authorized: curator role required', 'authenticated cannot execute skip_ingredient_enrichment');
RESET ROLE;
SELECT * FROM finish();
ROLLBACK;
