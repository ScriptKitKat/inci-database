BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT no_plan();
INSERT INTO auth.users(id,email) VALUES ('40000000-0000-0000-0000-000000000001','photos@example.test');
SELECT set_config('request.jwt.claims','{"sub":"40000000-0000-0000-0000-000000000001","role":"authenticated"}',true);
SELECT throws_ok($$SELECT submit_submission('Brand','Photo','Water',NULL,'[{"storage_path":"missing","sort_order":1}]')$$,'22023','a single photo must be the front photo','single label-only photo rejected');
SELECT throws_ok($$SELECT submit_submission('Brand','Photo','Water',NULL,'[{"storage_path":"missing","sort_order":0}]')$$,'22023','photo must be uploaded by caller','single front photo passes the count check');
SELECT throws_ok($$SELECT submit_submission('Brand','Photo','Water',NULL,'[{"storage_path":"a","sort_order":0},{"storage_path":"b","sort_order":1},{"storage_path":"c","sort_order":0}]')$$,'22023','provide no photos, a front photo, or front and label photos together','three photos rejected');
SELECT throws_ok($$SELECT submit_submission('Brand','Photo','Water',NULL,'{}')$$,'22023','provide no photos, a front photo, or front and label photos together','non-array photos rejected');
SELECT lives_ok($$SELECT submit_submission('Brand','No Photo','Water')$$,'submission without photos accepted');
INSERT INTO storage.objects(bucket_id,name,owner_id,metadata) VALUES
 ('product-submission-photos','40000000-0000-0000-0000-000000000001/front-only/front.jpg','40000000-0000-0000-0000-000000000001','{"size":30,"mimetype":"image/jpeg"}');
CREATE TEMP TABLE front_only_flow AS SELECT submit_submission('Brand','Front Only','Water',NULL,
 '[{"storage_path":"40000000-0000-0000-0000-000000000001/front-only/front.jpg","sort_order":0}]') AS id;
SELECT is((SELECT array_agg(sort_order) FROM submission_photos WHERE submission_id = (SELECT id FROM front_only_flow)), ARRAY[0], 'front-only submission stores the front photo');
INSERT INTO storage.objects(bucket_id,name,owner_id,metadata) VALUES
 ('product-submission-photos','40000000-0000-0000-0000-000000000001/request/front.jpg','40000000-0000-0000-0000-000000000001','{"size":10,"mimetype":"image/jpeg"}'),
 ('product-submission-photos','40000000-0000-0000-0000-000000000001/request/label.jpg','40000000-0000-0000-0000-000000000001','{"size":20,"mimetype":"image/jpeg"}');
CREATE TEMP TABLE photo_flow AS SELECT submit_submission('Brand','Photo','Water',NULL,
 '[{"storage_path":"40000000-0000-0000-0000-000000000001/request/front.jpg","sort_order":0},{"storage_path":"40000000-0000-0000-0000-000000000001/request/label.jpg","sort_order":1}]') AS id;
SELECT is((SELECT count(*) FROM submission_photos WHERE submission_id = (SELECT id FROM photo_flow)),2::bigint,'submission inserts both photos');
SELECT throws_ok($$SELECT submit_submission('Brand','Duplicate Front','Water',NULL,
 '[{"storage_path":"40000000-0000-0000-0000-000000000001/front-only/front.jpg","sort_order":0},{"storage_path":"40000000-0000-0000-0000-000000000001/request/front.jpg","sort_order":0}]')$$,'23505',NULL,'duplicate front photos rejected');
SELECT set_config('request.jwt.claims','{"role":"service_role"}',true);
CREATE TEMP TABLE photo_claim AS SELECT value job FROM claim_submission_jobs() value;
SELECT finish_submission_job((SELECT id FROM photo_flow),(SELECT (job->'job'->>'locked_at')::timestamptz FROM photo_claim WHERE (job->>'id')::uuid = (SELECT id FROM photo_flow)),'[{"position":0,"raw_text":"Water"}]');
SELECT finish_submission_job((SELECT id FROM front_only_flow),(SELECT (job->'job'->>'locked_at')::timestamptz FROM photo_claim WHERE (job->>'id')::uuid = (SELECT id FROM front_only_flow)),'[{"position":0,"raw_text":"Water"}]');
SELECT set_config('request.jwt.claims','{"sub":"40000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"glowly_curator":true}}',true);
SELECT is((SELECT count(*) FROM prepare_submission_photos((SELECT id FROM photo_flow))),2::bigint,'curator gets cross bucket copy plan');
SELECT throws_ok($$SELECT approve_submission((SELECT id FROM photo_flow),'[{"position":0,"resolution":"new"}]')$$,'P0001','copy approved photos through Storage API before approval','approval refuses missing copies');
SELECT is((SELECT count(*) FROM products),0::bigint,'missing copy rolls back product');
SELECT is((SELECT count(*) FROM ingredients WHERE inci_name NOT LIKE 'CI %'),0::bigint,'missing copy rolls back ingredient');
INSERT INTO storage.objects(bucket_id,name,metadata) SELECT destination_bucket,destination_path,o.metadata
  FROM prepare_submission_photos((SELECT id FROM photo_flow)) p JOIN storage.objects o ON o.bucket_id=p.source_bucket AND o.name=p.source_path;
SELECT lives_ok($$SELECT approve_submission((SELECT id FROM photo_flow),'[{"position":0,"resolution":"new"}]')$$,'approval records copied photos');
SELECT is((SELECT count(*) FROM product_images),2::bigint,'product images inserted');
SELECT ok(NOT EXISTS (SELECT 1 FROM product_images i LEFT JOIN storage.objects o ON o.bucket_id='product-images' AND o.name=i.storage_path WHERE o.id IS NULL),'approved image paths exist in public bucket');
SELECT is((SELECT uploaded_by FROM product_images LIMIT 1),'40000000-0000-0000-0000-000000000001'::uuid,'photo uploader retained');
SELECT is((SELECT array_agg(destination_path) FROM prepare_submission_photos((SELECT id FROM front_only_flow))), ARRAY[(SELECT id FROM front_only_flow)::text || '/0.jpg'], 'front-only copy plan has only the front photo');
INSERT INTO storage.objects(bucket_id,name,metadata) SELECT destination_bucket,destination_path,o.metadata
  FROM prepare_submission_photos((SELECT id FROM front_only_flow)) p JOIN storage.objects o ON o.bucket_id=p.source_bucket AND o.name=p.source_path;
SELECT lives_ok(format($q$SELECT approve_submission(%L, %L)$q$, (SELECT id FROM front_only_flow), jsonb_build_array(jsonb_build_object('position', 0, 'resolution', 'matched', 'ingredient_id', (SELECT id FROM ingredients WHERE inci_name = 'Water' LIMIT 1)))::text), 'front-only submission approved');
SELECT is((SELECT array_agg(sort_order) FROM product_images WHERE product_id = (SELECT product_id FROM submissions WHERE id = (SELECT id FROM front_only_flow))), ARRAY[0], 'front-only approval copies the single front photo');
SET LOCAL ROLE authenticated;
SELECT lives_ok($$INSERT INTO storage.objects(bucket_id,name) VALUES ('product-images','curator.jpg')$$,'curator may copy approved images');
SELECT set_config('request.jwt.claims','{"sub":"40000000-0000-0000-0000-000000000001","role":"authenticated"}',true);
SELECT throws_ok($$INSERT INTO storage.objects(bucket_id,name) VALUES ('product-images','unauthorized.jpg')$$,'42501',NULL,'public bucket read only for app');
RESET ROLE;
SELECT * FROM finish();
ROLLBACK;
