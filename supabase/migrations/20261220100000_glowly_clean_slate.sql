DO $$
DECLARE f record;
BEGIN
  FOR f IN SELECT p.oid::regprocedure AS signature FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname = ANY (ARRAY['add_ingredient_alias','add_ingredient_function','ai_publish_ingredient_tag','ai_reject_ingredient_tag','apply_curator_bulk','apply_ingredient_curation_decision','apply_ingredient_enrichment','apply_product_submission','apply_resolved_submission_product_name','assert_curator_or_service','attach_ingredient_enrichment_batch','attach_submission_verification_batch','audit_ingredient_tag','change_ingredient_function','claim_ingredient_enrichment','claim_ingredient_name_curation_queue','claim_product_submissions','claim_submission_verification','create_submission_verification_batch','curator_brand_snapshot','curator_brand_survivor','curator_bulk_run','curator_bulk_state','curator_fill_content','curator_function_catalog','curator_ingredient_snapshot','curator_preview_errors','curator_reason','curator_rename_function_assignments','curator_restore_row','curator_row_matches','curator_undo_plan','dispatch_submission_pipeline','enqueue_ingredient_name_curation','enqueue_ingredient_name_curation_window','ensure_ingredient_information','fail_ingredient_enrichment','fail_ingredient_name_curation_queue','fail_product_submission','fetch_ingredient_enrichment_batches','finalize_submission_verification','find_product_by_identity','find_product_formula_match','guard_active_brand','guard_function_assignments','guard_ingredient_reference','guard_merged_ingredient','ingredient_enrichment_context','ingredient_function_catalog','ingredient_functions_are_valid','ingredient_tag_candidates','ingredient_tag_catalog_snapshot','ingredient_tag_matches','ingredient_tag_review_candidates','ingredient_tag_snapshot','ingredient_tag_source','inherit_merged_ingredient_content','is_curator','lock_ai_reviewable_tag','lock_taggable_ingredient','mark_ingredient_tag_published','match_ingredient','match_ingredients_batch','merge_brands','merge_duplicate_ingredients','merge_ingredient_function','merge_ingredients','preview_brand_merge','preview_curator_bulk','preview_curator_undo','preview_ingredient_function','preview_ingredient_merge','product_submission_fingerprint','propose_ingredient_tags','publish_import_ingredient_tags','publish_ingredient_enrichment_review','publish_ingredient_tag','purge_stale_submissions','recover_stale_submission_verification','refresh_product_search_vector_for_brand','reject_product_submission','release_submission_verification_batch','remove_ingredient_alias','remove_ingredient_tag','rename_ingredient','rename_ingredient_function','republish_product','resolve_submission_token','restore_ingredient','restore_ingredient_function','restore_ingredient_tag','retire_ingredient','retire_ingredient_function','retry_ingredient_enrichment','review_ingredient_enrichment','revise_product_ingredients','save_ingredient_tag_catalog_entry','search_ingredients','set_updated_at','skip_ingredient_enrichment','submit_product_submission','sync_ingredient_detail_pointer','sync_remote_catalog_ingredient','undo_curator_change','unpublish_ingredient_tag','unpublish_product','update_brand','update_ingredient_information','update_ingredient_writeup','update_product_details','update_product_search_vector','upsert_ingredient_tag']) LOOP
    EXECUTE 'DROP FUNCTION IF EXISTS ' || f.signature || ' CASCADE';
  END LOOP;
END;
$$;

DROP TABLE IF EXISTS public.ingredient_tags CASCADE;
DROP TABLE IF EXISTS public.ingredient_tag_catalog CASCADE;
DROP TABLE IF EXISTS public.ingredient_enrichment_queue CASCADE;
DROP TABLE IF EXISTS public.ingredient_function_catalog_entries CASCADE;
DROP TABLE IF EXISTS public.ingredient_aliases CASCADE;
DROP TABLE IF EXISTS public.ingredient_information CASCADE;
DROP TABLE IF EXISTS public.ingredient_writeups CASCADE;
DROP TABLE IF EXISTS public.ingredient_sources CASCADE;
DROP TABLE IF EXISTS public.product_ingredient_metadata CASCADE;
DROP TABLE IF EXISTS public.product_metadata CASCADE;
DROP TABLE IF EXISTS public.product_ingredients CASCADE;
DROP TABLE IF EXISTS public.submission_tokens CASCADE;
DROP TABLE IF EXISTS public.submission_audit CASCADE;
DROP TABLE IF EXISTS public.submission_verification_batches CASCADE;
DROP TABLE IF EXISTS public.product_submissions CASCADE;
DROP TABLE IF EXISTS public.curator_audit CASCADE;
DROP TABLE IF EXISTS public.curator_reviewers CASCADE;
DROP TABLE IF EXISTS public.brand_product_domains CASCADE;
DROP TABLE IF EXISTS public.products CASCADE;
DROP TABLE IF EXISTS public.ingredients CASCADE;
DROP TABLE IF EXISTS public.brands CASCADE;
DROP TABLE IF EXISTS public.sources CASCADE;
DROP TABLE IF EXISTS public.ingestion_runs CASCADE;
DROP TABLE IF EXISTS public.ingredient_name_curation_queue CASCADE;
DROP TABLE IF EXISTS public.ingredient_name_curation_runs CASCADE;
DROP TABLE IF EXISTS public.ingredient_name_candidates CASCADE;
DROP TABLE IF EXISTS public.ingredient_name_evidence CASCADE;
DROP TABLE IF EXISTS public.ingredient_name_edges CASCADE;
DROP TABLE IF EXISTS public.ingredient_llm_batches CASCADE;
DROP TABLE IF EXISTS public.ingredient_llm_batch_items CASCADE;
DROP TABLE IF EXISTS public.ingredient_curation_decisions CASCADE;
DROP TABLE IF EXISTS public.ingredient_curation_apply_audit CASCADE;
DROP TYPE IF EXISTS public.ingredient_rating CASCADE;
DROP TYPE IF EXISTS public.irritancy_level CASCADE;
DROP TYPE IF EXISTS public.alias_type CASCADE;
DROP TYPE IF EXISTS public.editorial_status CASCADE;
DROP TYPE IF EXISTS public.source_type CASCADE;

CREATE TABLE public.brands (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL UNIQUE CHECK (btrim(name) <> ''),
  website text
);

CREATE TABLE public.products (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  brand_id uuid NOT NULL REFERENCES brands(id) ON DELETE RESTRICT,
  name text NOT NULL CHECK (btrim(name) <> ''),
  barcode text UNIQUE
);

CREATE TABLE public.ingredients (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  inci_name text NOT NULL UNIQUE CHECK (btrim(inci_name) <> ''),
  cosing_ref_no text,
  verified_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  verified_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  merged_into_id uuid REFERENCES ingredients(id) ON DELETE SET NULL CHECK (merged_into_id <> id)
);

CREATE TABLE public.sources (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  url text NOT NULL UNIQUE CHECK (url ~ '^https?://[^/[:space:]]+(/[^[:space:]]*)?$'),
  title text
);

CREATE TABLE public.submissions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  submitted_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  brand_name text NOT NULL CHECK (length(btrim(brand_name)) BETWEEN 1 AND 200),
  product_name text NOT NULL CHECK (length(btrim(product_name)) BETWEEN 1 AND 300),
  raw_ingredient_text text NOT NULL CHECK (length(btrim(raw_ingredient_text)) BETWEEN 1 AND 20000),
  fingerprint text NOT NULL UNIQUE CHECK (btrim(fingerprint) <> ''),
  status text NOT NULL CHECK (status IN ('pending','ready','approved','rejected','duplicate')) DEFAULT 'pending',
  product_id uuid REFERENCES products(id) ON DELETE SET NULL,
  reviewed_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  reviewed_at timestamptz,
  reject_reason text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.product_formulas (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id uuid NOT NULL REFERENCES products(id) ON DELETE CASCADE,
  version int NOT NULL CHECK (version > 0),
  is_current bool NOT NULL DEFAULT false,
  submission_id uuid NOT NULL REFERENCES submissions(id) ON DELETE RESTRICT,
  approved_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  approved_at timestamptz NOT NULL,
  UNIQUE (product_id, version)
);

CREATE TABLE public.product_ingredients (
  formula_id uuid NOT NULL REFERENCES product_formulas(id) ON DELETE CASCADE,
  position int NOT NULL CHECK (position >= 0),
  raw_text text NOT NULL CHECK (btrim(raw_text) <> ''),
  ingredient_id uuid REFERENCES ingredients(id) ON DELETE RESTRICT,
  is_optional bool NOT NULL DEFAULT false,
  PRIMARY KEY (formula_id, position)
);

CREATE TABLE public.product_images (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id uuid NOT NULL REFERENCES products(id) ON DELETE CASCADE,
  storage_path text NOT NULL CHECK (btrim(storage_path) <> ''),
  sort_order int NOT NULL CHECK (sort_order >= 0),
  uploaded_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.ingredient_aliases (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  ingredient_id uuid NOT NULL REFERENCES ingredients(id) ON DELETE CASCADE,
  alias text NOT NULL CHECK (btrim(alias) <> ''),
  alias_normalized text NOT NULL CHECK (btrim(alias_normalized) <> ''),
  UNIQUE (alias_normalized, ingredient_id)
);

CREATE TABLE public.ingredient_profiles (
  ingredient_id uuid NOT NULL REFERENCES ingredients(id) ON DELETE CASCADE PRIMARY KEY,
  rating text NOT NULL CHECK (rating IN ('wowza','goodie','neutral','ew_ew','unrated')),
  summary text NOT NULL CHECK (btrim(summary) <> ''),
  source_id uuid NOT NULL REFERENCES sources(id) ON DELETE RESTRICT,
  reviewed_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  reviewed_at timestamptz NOT NULL
);

CREATE TABLE public.functions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code text NOT NULL UNIQUE CHECK (btrim(code) <> ''),
  label text NOT NULL CHECK (btrim(label) <> ''),
  description text
);

CREATE TABLE public.ingredient_functions (
  ingredient_id uuid NOT NULL REFERENCES ingredients(id) ON DELETE CASCADE,
  function_id uuid NOT NULL REFERENCES functions(id) ON DELETE CASCADE,
  source_id uuid NOT NULL REFERENCES sources(id) ON DELETE RESTRICT,
  PRIMARY KEY (ingredient_id, function_id)
);

CREATE TABLE public.tags (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  type text NOT NULL CHECK (type IN ('benefit','concern','allergen','skin_type')),
  label text NOT NULL CHECK (btrim(label) <> ''),
  UNIQUE (type, label)
);

CREATE TABLE public.ingredient_tags (
  ingredient_id uuid NOT NULL REFERENCES ingredients(id) ON DELETE CASCADE,
  tag_id uuid NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
  source_id uuid REFERENCES sources(id) ON DELETE SET NULL,
  PRIMARY KEY (ingredient_id, tag_id)
);

CREATE TABLE public.ingredient_notes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  ingredient_id uuid NOT NULL REFERENCES ingredients(id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (btrim(kind) <> ''),
  body text NOT NULL CHECK (btrim(body) <> ''),
  sort_order int NOT NULL CHECK (sort_order >= 0),
  source_id uuid NOT NULL REFERENCES sources(id) ON DELETE RESTRICT
);

CREATE TABLE public.ingredient_warnings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  ingredient_id uuid NOT NULL REFERENCES ingredients(id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('time_of_day','body_area','interaction','sun')),
  scope text NOT NULL CHECK (scope IN ('am','pm','eye_area','lips','broken_skin')),
  severity text NOT NULL CHECK (severity IN ('info','caution','avoid')),
  message text NOT NULL CHECK (btrim(message) <> ''),
  source_id uuid NOT NULL REFERENCES sources(id) ON DELETE RESTRICT
);

CREATE TABLE public.ingredient_regulations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  ingredient_id uuid NOT NULL REFERENCES ingredients(id) ON DELETE CASCADE,
  authority text NOT NULL CHECK (btrim(authority) <> ''),
  status text NOT NULL CHECK (status IN ('allowed','restricted','prohibited','not_listed')),
  annex_ref text,
  max_concentration text,
  conditions text,
  source_id uuid NOT NULL REFERENCES sources(id) ON DELETE RESTRICT,
  checked_at date NOT NULL
);

CREATE TABLE public.ingredient_sources (
  ingredient_id uuid NOT NULL REFERENCES ingredients(id) ON DELETE CASCADE,
  source_id uuid NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
  supports text NOT NULL CHECK (supports IN ('existence','function','regulation','rating')),
  PRIMARY KEY (ingredient_id, source_id, supports)
);

CREATE TABLE public.submission_photos (
  submission_id uuid NOT NULL REFERENCES submissions(id) ON DELETE CASCADE,
  storage_path text NOT NULL CHECK (btrim(storage_path) <> ''),
  sort_order int NOT NULL CHECK (sort_order >= 0),
  PRIMARY KEY (submission_id, sort_order)
);

CREATE TABLE public.submission_jobs (
  submission_id uuid NOT NULL REFERENCES submissions(id) ON DELETE CASCADE PRIMARY KEY,
  locked_at timestamptz,
  attempts int NOT NULL DEFAULT 0 CHECK (attempts >= 0),
  last_error text,
  llm_batch_id text
);

CREATE TABLE public.submission_tokens (
  submission_id uuid NOT NULL REFERENCES submissions(id) ON DELETE CASCADE,
  position int NOT NULL CHECK (position >= 0),
  raw_text text NOT NULL CHECK (btrim(raw_text) <> ''),
  normalized text NOT NULL CHECK (btrim(normalized) <> ''),
  suggested_ingredient_id uuid REFERENCES ingredients(id) ON DELETE SET NULL,
  suggestion_source text CHECK (suggestion_source IN ('exact','alias','llm')),
  confidence real CHECK (confidence >= 0 AND confidence <= 1),
  evidence jsonb,
  ingredient_id uuid REFERENCES ingredients(id) ON DELETE SET NULL,
  resolution text NOT NULL CHECK (resolution IN ('pending','matched','new','junk')) DEFAULT 'pending',
  PRIMARY KEY (submission_id, position)
);

CREATE TABLE public.audit_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  entity_type text NOT NULL CHECK (btrim(entity_type) <> ''),
  entity_id uuid NOT NULL,
  action text NOT NULL CHECK (btrim(action) <> ''),
  "before" jsonb,
  "after" jsonb,
  actor uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  reason text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.ingredient_drafts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  ingredient_id uuid NOT NULL REFERENCES ingredients(id) ON DELETE CASCADE,
  proposal jsonb NOT NULL CHECK (jsonb_typeof(proposal) = 'array' AND jsonb_array_length(proposal) > 0),
  status text NOT NULL CHECK (status IN ('pending','published','discarded')) DEFAULT 'pending',
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  reviewed_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  reviewed_at timestamptz
);

CREATE UNIQUE INDEX brands_name_lower ON brands (lower(name));
CREATE UNIQUE INDEX products_brand_name_lower ON products (brand_id, lower(name));
CREATE UNIQUE INDEX product_formulas_current ON product_formulas (product_id) WHERE is_current;
CREATE INDEX ingredients_normalized ON ingredients (inci_normalize(inci_name));
CREATE INDEX ingredients_name_trgm ON ingredients USING gin (inci_name gin_trgm_ops);
CREATE INDEX ingredient_aliases_normalized ON ingredient_aliases (alias_normalized);
CREATE INDEX submissions_queue ON submissions (status, created_at);
CREATE INDEX product_ingredients_ingredient ON product_ingredients (ingredient_id);
CREATE INDEX ingredient_drafts_queue ON ingredient_drafts (ingredient_id) WHERE status = 'pending';

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('product-images', 'product-images', true, 5242880, '{image/jpeg}');
CREATE POLICY product_images_read ON storage.objects FOR SELECT TO anon, authenticated
USING (bucket_id = 'product-images');
ALTER TABLE brands ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON brands FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE products ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON products FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE ingredients ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ingredients FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE sources ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sources FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE submissions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON submissions FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE product_formulas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON product_formulas FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE product_ingredients ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON product_ingredients FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE product_images ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON product_images FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE ingredient_aliases ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ingredient_aliases FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE ingredient_profiles ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ingredient_profiles FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE functions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON functions FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE ingredient_functions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ingredient_functions FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE tags ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tags FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE ingredient_tags ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ingredient_tags FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE ingredient_notes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ingredient_notes FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE ingredient_warnings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ingredient_warnings FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE ingredient_regulations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ingredient_regulations FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE ingredient_sources ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ingredient_sources FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE submission_photos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON submission_photos FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE submission_jobs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON submission_jobs FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE submission_tokens ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON submission_tokens FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE audit_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON audit_log FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE ingredient_drafts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ingredient_drafts FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON brands TO anon, authenticated, service_role;
CREATE POLICY catalog_read ON brands FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON functions TO anon, authenticated, service_role;
CREATE POLICY catalog_read ON functions FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON ingredient_aliases TO anon, authenticated, service_role;
CREATE POLICY catalog_read ON ingredient_aliases FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON ingredient_functions TO anon, authenticated, service_role;
CREATE POLICY catalog_read ON ingredient_functions FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON ingredient_notes TO anon, authenticated, service_role;
CREATE POLICY catalog_read ON ingredient_notes FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON ingredient_profiles TO anon, authenticated, service_role;
CREATE POLICY catalog_read ON ingredient_profiles FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON ingredient_regulations TO anon, authenticated, service_role;
CREATE POLICY catalog_read ON ingredient_regulations FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON ingredient_sources TO anon, authenticated, service_role;
CREATE POLICY catalog_read ON ingredient_sources FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON ingredient_tags TO anon, authenticated, service_role;
CREATE POLICY catalog_read ON ingredient_tags FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON ingredient_warnings TO anon, authenticated, service_role;
CREATE POLICY catalog_read ON ingredient_warnings FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON ingredients TO anon, authenticated, service_role;
CREATE POLICY catalog_read ON ingredients FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON product_formulas TO anon, authenticated, service_role;
CREATE POLICY catalog_read ON product_formulas FOR SELECT TO anon, authenticated USING (is_current);
GRANT SELECT ON product_images TO anon, authenticated, service_role;
CREATE POLICY catalog_read ON product_images FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON product_ingredients TO anon, authenticated, service_role;
CREATE POLICY catalog_read ON product_ingredients FOR SELECT TO anon, authenticated USING (EXISTS (SELECT 1 FROM product_formulas f WHERE f.id = formula_id AND f.is_current));
GRANT SELECT ON products TO anon, authenticated, service_role;
CREATE POLICY catalog_read ON products FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON sources TO anon, authenticated, service_role;
CREATE POLICY catalog_read ON sources FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON tags TO anon, authenticated, service_role;
CREATE POLICY catalog_read ON tags FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON submission_photos TO service_role;
GRANT SELECT ON submission_jobs TO service_role;
GRANT SELECT ON submission_tokens TO service_role;
GRANT SELECT ON audit_log TO service_role;
GRANT SELECT ON submissions TO service_role;
GRANT SELECT ON ingredient_drafts TO service_role;
GRANT SELECT ON submissions TO authenticated;
CREATE POLICY submissions_own ON submissions FOR SELECT TO authenticated USING (submitted_by = (SELECT auth.uid()));

CREATE OR REPLACE FUNCTION public.delete_my_account() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_user uuid := auth.uid();
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'sign in to delete your account' USING ERRCODE = '42501'; END IF;
  DELETE FROM skin_profiles WHERE user_id = v_user;
  UPDATE submissions SET submitted_by = NULL WHERE submitted_by = v_user;
  DELETE FROM auth.users WHERE id = v_user;
END;
$$;
REVOKE ALL ON FUNCTION delete_my_account() FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION delete_my_account() TO authenticated;
