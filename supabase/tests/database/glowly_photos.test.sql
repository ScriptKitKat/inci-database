BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT no_plan();
INSERT INTO auth.users(id,email) VALUES ('40000000-0000-0000-0000-000000000001','photos@example.test');
SELECT set_config('request.jwt.claims','{"sub":"40000000-0000-0000-0000-000000000001","role":"authenticated"}',true);
SELECT throws_ok($$SELECT submit_submission('Brand','Photo','Water',NULL,'[{"storage_path":"missing","sort_order":0}]')$$,'22023','provide front and label photos together','photos require front and label pair');
INSERT INTO storage.objects(bucket_id,name,owner_id,metadata) VALUES
 ('product-submission-photos','40000000-0000-0000-0000-000000000001/request/front.jpg','40000000-0000-0000-0000-000000000001','{"size":10,"mimetype":"image/jpeg"}'),
 ('product-submission-photos','40000000-0000-0000-0000-000000000001/request/label.jpg','40000000-0000-0000-0000-000000000001','{"size":20,"mimetype":"image/jpeg"}');
CREATE TEMP TABLE photo_flow AS SELECT submit_submission('Brand','Photo','Water',NULL,
 '[{"storage_path":"40000000-0000-0000-0000-000000000001/request/front.jpg","sort_order":0},{"storage_path":"40000000-0000-0000-0000-000000000001/request/label.jpg","sort_order":1}]') AS id;
SELECT is((SELECT count(*) FROM submission_photos),2::bigint,'submission inserts both photos');
SELECT set_config('request.jwt.claims','{"role":"service_role"}',true);
CREATE TEMP TABLE photo_claim AS SELECT value job FROM claim_submission_jobs() value;
SELECT finish_submission_job((SELECT id FROM photo_flow),(SELECT (job->'job'->>'locked_at')::timestamptz FROM photo_claim),'[{"position":0,"raw_text":"Water"}]');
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
SET LOCAL ROLE authenticated;
SELECT lives_ok($$INSERT INTO storage.objects(bucket_id,name) VALUES ('product-images','curator.jpg')$$,'curator may copy approved images');
SELECT set_config('request.jwt.claims','{"sub":"40000000-0000-0000-0000-000000000001","role":"authenticated"}',true);
SELECT throws_ok($$INSERT INTO storage.objects(bucket_id,name) VALUES ('product-images','unauthorized.jpg')$$,'42501',NULL,'public bucket read only for app');
RESET ROLE;
SELECT * FROM finish();
ROLLBACK;
