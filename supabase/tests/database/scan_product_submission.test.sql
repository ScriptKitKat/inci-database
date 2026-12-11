BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT plan(46);

INSERT INTO auth.users (id, email) VALUES
  ('30000000-0000-0000-0000-000000000001', 'scanner@example.com'),
  ('30000000-0000-0000-0000-000000000002', 'neighbor@example.com');

INSERT INTO storage.buckets (id, name, public)
VALUES ('scan-test-other-bucket', 'scan-test-other-bucket', false);

INSERT INTO storage.objects (bucket_id, name, owner_id) VALUES
  ('product-submission-photos', '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000010/label.jpg', '30000000-0000-0000-0000-000000000002'),
  ('product-submission-photos', '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000010/front.jpg', '30000000-0000-0000-0000-000000000002');

SELECT results_eq(
  $$ SELECT public, file_size_limit, allowed_mime_types
     FROM storage.buckets WHERE id = 'product-submission-photos' $$,
  $$ VALUES (false, 5242880::BIGINT, '{image/jpeg}'::TEXT[]) $$,
  'the photo bucket is private, 5 MB and JPEG only'
);
SELECT is(
  (SELECT string_agg(format('%s %s %s', policyname, cmd, roles), ', ')
   FROM pg_policies
   WHERE schemaname = 'storage' AND tablename = 'objects'
     AND (qual LIKE '%product-submission-photos%'
          OR with_check LIKE '%product-submission-photos%')),
  'product_submission_photos_insert_own INSERT {authenticated}',
  'the photo bucket has exactly one policy and it only allows authenticated inserts'
);
SELECT ok(
  to_regprocedure('public.submit_product_submission(text, text, text)') IS NULL,
  'the old three-argument overload is gone'
);
SELECT ok(
  has_function_privilege('authenticated',
    'public.submit_product_submission(text, text, text, text, text, text)', 'EXECUTE')
  AND NOT has_function_privilege('anon',
    'public.submit_product_submission(text, text, text, text, text, text)', 'EXECUTE'),
  'only authenticated users can execute the submission rpc'
);

SET LOCAL ROLE anon;
SELECT throws_ok(
  $$ INSERT INTO storage.objects (bucket_id, name)
     VALUES ('product-submission-photos',
             '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000a/label.jpg') $$,
  '42501', NULL, 'anonymous callers cannot upload photos'
);
SELECT throws_ok(
  $$ SELECT submit_product_submission('Acme', 'Serum', 'Water') $$,
  '42501', NULL, 'anonymous callers cannot execute the submission rpc'
);
RESET ROLE;

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"30000000-0000-0000-0000-000000000002","role":"authenticated"}';
SELECT lives_ok(
  $$ INSERT INTO storage.objects (bucket_id, name, owner_id) VALUES
     ('product-submission-photos', '30000000-0000-0000-0000-000000000002/40000000-0000-0000-0000-00000000000f/label.jpg', '30000000-0000-0000-0000-000000000002'),
     ('product-submission-photos', '30000000-0000-0000-0000-000000000002/40000000-0000-0000-0000-00000000000f/front.jpg', '30000000-0000-0000-0000-000000000002') $$,
  'a second user uploads their own photos'
);

SET LOCAL request.jwt.claims = '{"sub":"30000000-0000-0000-0000-000000000001","role":"authenticated"}';
SELECT lives_ok(
  $$ INSERT INTO storage.objects (bucket_id, name, owner_id) VALUES
     ('product-submission-photos', '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000a/label.jpg', '30000000-0000-0000-0000-000000000001'),
     ('product-submission-photos', '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000a/front.jpg', '30000000-0000-0000-0000-000000000001'),
     ('product-submission-photos', '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000b/label.jpg', '30000000-0000-0000-0000-000000000001'),
     ('product-submission-photos', '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000b/front.jpg', '30000000-0000-0000-0000-000000000001'),
     ('product-submission-photos', '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000c/label.jpg', '30000000-0000-0000-0000-000000000001'),
     ('product-submission-photos', '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000c/front.jpg', '30000000-0000-0000-0000-000000000001'),
     ('product-submission-photos', '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000e/label.jpg', '30000000-0000-0000-0000-000000000001') $$,
  'a signed-in user uploads label and front photos under their own folder'
);
SELECT throws_ok(
  $$ INSERT INTO storage.objects (bucket_id, name, owner_id)
     VALUES ('product-submission-photos', '30000000-0000-0000-0000-000000000002/40000000-0000-0000-0000-00000000000a/label.jpg', '30000000-0000-0000-0000-000000000001') $$,
  '42501', NULL, 'users cannot upload into another user''s folder'
);
SELECT throws_ok(
  $$ INSERT INTO storage.objects (bucket_id, name, owner_id)
     VALUES ('product-submission-photos', '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000a/back.jpg', '30000000-0000-0000-0000-000000000001') $$,
  '42501', NULL, 'only label.jpg and front.jpg can be uploaded'
);
SELECT throws_ok(
  $$ INSERT INTO storage.objects (bucket_id, name, owner_id)
     VALUES ('product-submission-photos', '30000000-0000-0000-0000-000000000001/label.jpg', '30000000-0000-0000-0000-000000000001') $$,
  '42501', NULL, 'photos must sit inside a request folder'
);
SELECT throws_ok(
  $$ INSERT INTO storage.objects (bucket_id, name, owner_id)
     VALUES ('product-submission-photos', '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000A/label.jpg', '30000000-0000-0000-0000-000000000001') $$,
  '42501', NULL, 'request folders must be lowercase uuids'
);
SELECT throws_ok(
  $$ INSERT INTO storage.objects (bucket_id, name, owner_id)
     VALUES ('scan-test-other-bucket', '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000a/label.jpg', '30000000-0000-0000-0000-000000000001') $$,
  '42501', NULL, 'the photo policy does not open other buckets'
);
SELECT is_empty(
  $$ SELECT name FROM storage.objects WHERE bucket_id = 'product-submission-photos' $$,
  'users cannot read or list photos, including their own'
);

UPDATE storage.objects
SET name = '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000a/front.jpg'
WHERE bucket_id = 'product-submission-photos';
SET LOCAL storage.allow_delete_query = 'true';
DELETE FROM storage.objects WHERE bucket_id = 'product-submission-photos';
RESET storage.allow_delete_query;
RESET ROLE;

SELECT results_eq(
  $$ SELECT count(*)::INTEGER, count(DISTINCT name)::INTEGER
     FROM storage.objects WHERE bucket_id = 'product-submission-photos' $$,
  $$ VALUES (11, 11) $$,
  'users cannot update or delete photos, including their own'
);

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub":"30000000-0000-0000-0000-000000000001","role":"authenticated"}';

SELECT is(
  is_curator(),
  false,
  'app users are never curators'
);
SELECT lives_ok(
  $$ CREATE TEMP TABLE search_submission AS
     SELECT submit_product_submission(
       p_brand_name => 'Acme',
       p_product_name => 'Search Serum',
       p_raw_ingredient_text => 'Water, Glycerin'
     ) AS id $$,
  'the shipped three-named-argument search call still works'
);
SELECT lives_ok(
  $$ CREATE TEMP TABLE scan_submission AS
     SELECT submit_product_submission(
       'Acme', 'Scan Toner', 'Water, Niacinamide', 'scan',
       '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000a/label.jpg',
       '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000a/front.jpg'
     ) AS id $$,
  'a scan submission with uploaded photos succeeds'
);
SELECT is(
  submit_product_submission(
    'acme', 'scan toner', 'Water,  Niacinamide', 'scan',
    '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000a/label.jpg',
    '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000a/front.jpg'
  ),
  (SELECT id FROM scan_submission),
  'retrying a scan submission returns the same id'
);

SELECT throws_ok(
  $$ SELECT submit_product_submission('Acme', 'Other', 'Water', 'camera') $$,
  '22023', 'source must be search or scan', 'unknown sources are rejected'
);
SELECT throws_ok(
  $$ SELECT submit_product_submission('Acme', 'Other', 'Water', NULL) $$,
  '22023', 'source must be search or scan', 'a null source is rejected'
);
SELECT throws_ok(
  $$ SELECT submit_product_submission('Acme', 'Other', 'Water', 'search',
       '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000b/label.jpg',
       '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000b/front.jpg') $$,
  '22023', 'search submissions cannot include photos', 'search submissions cannot carry photos'
);
SELECT throws_ok(
  $$ SELECT submit_product_submission('Acme', 'Other', 'Water', 'search', NULL,
       '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000b/front.jpg') $$,
  '22023', 'search submissions cannot include photos', 'search submissions cannot carry a single photo'
);
SELECT throws_ok(
  $$ SELECT submit_product_submission('Acme', 'Other', 'Water', 'scan') $$,
  '22023', 'scan submissions require a label photo and a front photo', 'scan submissions require photos'
);
SELECT throws_ok(
  $$ SELECT submit_product_submission('Acme', 'Other', 'Water', 'scan',
       '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000b/label.jpg', NULL) $$,
  '22023', 'scan submissions require a label photo and a front photo', 'scan submissions require the front photo'
);
SELECT throws_ok(
  $$ SELECT submit_product_submission('Acme', 'Other', 'Water', 'scan',
       '30000000-0000-0000-0000-000000000002/40000000-0000-0000-0000-00000000000f/label.jpg',
       '30000000-0000-0000-0000-000000000002/40000000-0000-0000-0000-00000000000f/front.jpg') $$,
  '22023', NULL, 'scan submissions cannot use another user''s photos'
);
SELECT throws_ok(
  $$ SELECT submit_product_submission('Acme', 'Other', 'Water', 'scan',
       '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000b/label.jpg',
       '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000c/front.jpg') $$,
  '22023', NULL, 'both photos must come from the same request folder'
);
SELECT throws_ok(
  $$ SELECT submit_product_submission('Acme', 'Other', 'Water', 'scan',
       '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000b/front.jpg',
       '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000b/label.jpg') $$,
  '22023', NULL, 'label and front photos must use their own file names'
);
SELECT throws_ok(
  $$ SELECT submit_product_submission('Acme', 'Other', 'Water', 'scan',
       '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000B/label.jpg',
       '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000B/front.jpg') $$,
  '22023', NULL, 'photo paths must use lowercase uuids'
);
SELECT throws_ok(
  $$ SELECT submit_product_submission('Acme', 'Other', 'Water', 'scan',
       '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000d/label.jpg',
       '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000d/front.jpg') $$,
  '22023', 'label photo has not been uploaded', 'scan submissions require the label photo to exist'
);
SELECT throws_ok(
  $$ SELECT submit_product_submission('Acme', 'Other', 'Water', 'scan',
       '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000e/label.jpg',
       '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000e/front.jpg') $$,
  '22023', 'front photo has not been uploaded', 'scan submissions require the front photo to exist'
);
SELECT throws_ok(
  $$ SELECT submit_product_submission('Acme', 'Other', 'Water', 'scan',
       '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000010/label.jpg',
       '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000010/front.jpg') $$,
  '22023', 'label photo has not been uploaded', 'scan submissions require photos the caller uploaded'
);

SELECT lives_ok(
  $$ CREATE TEMP TABLE attach_target AS
     SELECT submit_product_submission('Acme', 'Attach Cream', 'Water, Squalane') AS id $$,
  'a search submission is created without photos'
);
SELECT is(
  submit_product_submission('Acme', 'Attach Cream', 'Water, Squalane', 'scan',
    '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000b/label.jpg',
    '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000b/front.jpg'),
  (SELECT id FROM attach_target),
  'a scan of an open photo-less duplicate returns its id'
);
SELECT is(
  submit_product_submission('Acme', 'Attach Cream', 'Water, Squalane', 'scan',
    '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000c/label.jpg',
    '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000c/front.jpg'),
  (SELECT id FROM attach_target),
  'a later scan of the same duplicate returns the same id'
);
SELECT is(
  submit_product_submission('Acme', 'Attach Cream', 'Water, Squalane'),
  (SELECT id FROM attach_target),
  'a later search call for the duplicate returns the same id'
);
RESET ROLE;

SELECT results_eq(
  $$ SELECT source, label_photo_path, front_photo_path
     FROM product_submissions WHERE id = (SELECT id FROM search_submission) $$,
  $$ VALUES ('search'::TEXT, NULL::TEXT, NULL::TEXT) $$,
  'search submissions are stored as search without photos'
);
SELECT results_eq(
  $$ SELECT source, label_photo_path, front_photo_path
     FROM product_submissions WHERE id = (SELECT id FROM scan_submission) $$,
  $$ VALUES ('scan'::TEXT,
             '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000a/label.jpg'::TEXT,
             '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000a/front.jpg'::TEXT) $$,
  'scan submissions store their source and photo paths'
);
SELECT results_eq(
  $$ SELECT source, label_photo_path, front_photo_path
     FROM product_submissions WHERE id = (SELECT id FROM attach_target) $$,
  $$ VALUES ('scan'::TEXT,
             '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000b/label.jpg'::TEXT,
             '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000b/front.jpg'::TEXT) $$,
  'the first scan attaches photos to the duplicate and later calls never overwrite them'
);
SELECT results_eq(
  $$ SELECT ps.product_name, a.action, a.actor, a.payload ->> 'source'
     FROM submission_audit a JOIN product_submissions ps ON ps.id = a.submission_id
     ORDER BY ps.product_name, a.action DESC $$,
  $$ VALUES
     ('Attach Cream'::TEXT, 'submitted'::TEXT, '30000000-0000-0000-0000-000000000001'::TEXT, 'search'::TEXT),
     ('Attach Cream', 'photos_attached', '30000000-0000-0000-0000-000000000001', 'scan'),
     ('Scan Toner', 'submitted', '30000000-0000-0000-0000-000000000001', 'scan'),
     ('Search Serum', 'submitted', '30000000-0000-0000-0000-000000000001', 'search') $$,
  'inserts are audited with their source and photos are attached exactly once'
);
SELECT is(
  (SELECT payload ->> 'label_photo_path' FROM submission_audit WHERE action = 'photos_attached'),
  '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000b/label.jpg',
  'the photo attachment audit records the attached paths'
);
SELECT is(
  (SELECT count(*)::INTEGER FROM product_submissions),
  3,
  'rejected calls create no submissions'
);

SELECT throws_ok(
  $$ INSERT INTO product_submissions (submitted_by, brand_name, product_name, raw_ingredient_text, label_photo_path)
     VALUES ('30000000-0000-0000-0000-000000000002', 'Acme', 'Half', 'Water',
             '30000000-0000-0000-0000-000000000002/40000000-0000-0000-0000-00000000000f/label.jpg') $$,
  '23514', NULL, 'photo paths are stored as a pair'
);
SELECT throws_ok(
  $$ INSERT INTO product_submissions (submitted_by, brand_name, product_name, raw_ingredient_text, label_photo_path, front_photo_path)
     VALUES ('30000000-0000-0000-0000-000000000002', 'Acme', 'Foreign', 'Water',
             '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000a/label.jpg',
             '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000a/front.jpg') $$,
  '23514', NULL, 'stored photo paths must belong to the submitter'
);
SELECT throws_ok(
  $$ INSERT INTO product_submissions (brand_name, product_name, raw_ingredient_text, source)
     VALUES ('Acme', 'Manual', 'Water', 'manual') $$,
  '23514', NULL, 'source only accepts search or scan'
);
SELECT lives_ok(
  $$ INSERT INTO product_submissions (brand_name, product_name, raw_ingredient_text)
     VALUES ('Acme', 'Pipeline Entry', 'Water') $$,
  'pipeline and manual inserts without a source still work'
);

SELECT * FROM finish();
ROLLBACK;
