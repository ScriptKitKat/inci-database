CREATE FUNCTION require_glowly_curator() RETURNS uuid
LANGUAGE plpgsql STABLE SET search_path = public, pg_temp AS $$
BEGIN
  IF auth.uid() IS NULL OR coalesce(auth.jwt()->'app_metadata'->>'glowly_curator', 'false') <> 'true' THEN
    RAISE EXCEPTION 'curator authentication required' USING ERRCODE = '42501';
  END IF;
  RETURN auth.uid();
END;
$$;

CREATE FUNCTION enforce_ingredient_verification() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
DECLARE v_id uuid;
BEGIN
  IF TG_TABLE_NAME = 'ingredients' THEN v_id := NEW.id;
  ELSE v_id := OLD.ingredient_id;
  END IF;
  PERFORM 1 FROM ingredients WHERE id = v_id FOR UPDATE;
  IF EXISTS (SELECT 1 FROM ingredients i WHERE i.id = v_id AND i.verified_at IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM ingredient_sources s WHERE s.ingredient_id = i.id AND s.supports = 'existence')) THEN
    RAISE EXCEPTION 'verified ingredient requires existence evidence' USING ERRCODE = '23514';
  END IF;
  RETURN NULL;
END;
$$;
CREATE CONSTRAINT TRIGGER ingredients_verified_evidence AFTER INSERT OR UPDATE ON ingredients
DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW EXECUTE FUNCTION enforce_ingredient_verification();
CREATE CONSTRAINT TRIGGER ingredient_sources_verified_evidence AFTER DELETE OR UPDATE ON ingredient_sources
DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW EXECUTE FUNCTION enforce_ingredient_verification();

CREATE FUNCTION enforce_verified_profile() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  PERFORM 1 FROM ingredients WHERE id = NEW.ingredient_id AND verified_at IS NOT NULL AND merged_into_id IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'profile requires verified active ingredient' USING ERRCODE = '23514'; END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER ingredient_profiles_verified BEFORE INSERT OR UPDATE ON ingredient_profiles
FOR EACH ROW EXECUTE FUNCTION enforce_verified_profile();
CREATE FUNCTION protect_profile_verification() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF NEW.verified_at IS NULL AND EXISTS (SELECT 1 FROM ingredient_profiles WHERE ingredient_id = NEW.id) THEN
    RAISE EXCEPTION 'profile requires verified ingredient' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER ingredients_profile_verified BEFORE UPDATE ON ingredients
FOR EACH ROW EXECUTE FUNCTION protect_profile_verification();

CREATE FUNCTION normalize_ingredient_alias() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  NEW.alias_normalized := inci_normalize(NEW.alias);
  RETURN NEW;
END;
$$;
CREATE TRIGGER ingredient_aliases_normalize BEFORE INSERT OR UPDATE ON ingredient_aliases
FOR EACH ROW EXECUTE FUNCTION normalize_ingredient_alias();

CREATE FUNCTION submit_submission(p_brand_name text, p_product_name text, p_raw_ingredient_text text,
  p_product_id uuid DEFAULT NULL, p_photos jsonb DEFAULT '[]', p_fingerprint text DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_id uuid; p jsonb; v_fingerprint text;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'sign in to submit' USING ERRCODE = '42501'; END IF;
  IF p_photos IS NULL OR jsonb_typeof(p_photos) <> 'array' OR jsonb_array_length(p_photos) NOT IN (0,2) THEN
    RAISE EXCEPTION 'provide front and label photos together' USING ERRCODE = '22023';
  END IF;
  v_fingerprint := encode(extensions.digest(jsonb_build_array(inci_normalize(p_brand_name),
    inci_normalize(p_product_name), lower(btrim(regexp_replace(p_raw_ingredient_text, '[[:space:]]+', ' ', 'g'))), p_product_id)::text, 'sha256'), 'hex');
  IF p_fingerprint IS NOT NULL AND p_fingerprint <> v_fingerprint THEN
    RAISE EXCEPTION 'fingerprint does not match submission' USING ERRCODE = '22023';
  END IF;
  INSERT INTO submissions(submitted_by, brand_name, product_name, raw_ingredient_text, product_id, fingerprint)
  VALUES (auth.uid(), btrim(p_brand_name), btrim(p_product_name), p_raw_ingredient_text, p_product_id, v_fingerprint)
  RETURNING id INTO v_id;
  FOR p IN SELECT value FROM jsonb_array_elements(p_photos) LOOP
    IF NOT EXISTS (SELECT 1 FROM storage.objects o WHERE o.bucket_id = 'product-submission-photos'
      AND o.name = p->>'storage_path' AND o.owner_id = auth.uid()::text
      AND starts_with(o.name, auth.uid()::text || '/')) THEN
      RAISE EXCEPTION 'photo must be uploaded by caller' USING ERRCODE = '22023';
    END IF;
    IF (p->>'sort_order')::int NOT IN (0,1) THEN RAISE EXCEPTION 'photo order must be front 0 or label 1'; END IF;
    INSERT INTO submission_photos VALUES (v_id, p->>'storage_path', (p->>'sort_order')::int);
  END LOOP;
  INSERT INTO submission_jobs(submission_id) VALUES (v_id);
  INSERT INTO audit_log(entity_type, entity_id, action, actor) VALUES ('submission', v_id, 'submit', auth.uid());
  RETURN v_id;
END;
$$;

CREATE FUNCTION claim_submission_jobs(p_limit int DEFAULT 25, p_stale_minutes int DEFAULT 30, p_max_attempts int DEFAULT 3)
RETURNS SETOF jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE j record;
BEGIN
  IF p_limit NOT BETWEEN 1 AND 100 OR p_stale_minutes < 1 OR p_max_attempts < 1 THEN RAISE EXCEPTION 'invalid claim limits'; END IF;
  FOR j IN SELECT s.id FROM submissions s JOIN submission_jobs q ON q.submission_id = s.id
    WHERE s.status = 'pending' AND q.attempts < p_max_attempts
      AND (q.locked_at IS NULL OR q.locked_at < now() - make_interval(mins => p_stale_minutes))
    ORDER BY s.created_at, s.id LIMIT p_limit FOR UPDATE OF q SKIP LOCKED LOOP
    UPDATE submission_jobs SET locked_at = clock_timestamp(), attempts = attempts + 1, last_error = NULL
      WHERE submission_id = j.id;
    RETURN NEXT (SELECT to_jsonb(s) || jsonb_build_object('job', to_jsonb(q))
      FROM submissions s JOIN submission_jobs q ON q.submission_id = s.id WHERE s.id = j.id);
  END LOOP;
END;
$$;

CREATE FUNCTION finish_submission_job(p_id uuid, p_locked_at timestamptz, p_tokens jsonb, p_duplicate_product_id uuid DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE t jsonb;
BEGIN
  PERFORM 1 FROM submissions WHERE id = p_id AND status = 'pending' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'submission is not pending'; END IF;
  PERFORM 1 FROM submission_jobs WHERE submission_id = p_id AND locked_at = p_locked_at FOR UPDATE;
  IF NOT FOUND OR p_locked_at IS NULL THEN RAISE EXCEPTION 'stale worker claim'; END IF;
  IF jsonb_typeof(p_tokens) <> 'array' OR jsonb_array_length(p_tokens) = 0 THEN RAISE EXCEPTION 'tokens required'; END IF;
  DELETE FROM submission_tokens WHERE submission_id = p_id;
  FOR t IN SELECT value FROM jsonb_array_elements(p_tokens) LOOP
    INSERT INTO submission_tokens(submission_id, position, raw_text, normalized, suggested_ingredient_id, suggestion_source, confidence, evidence)
    VALUES (p_id, (t->>'position')::int, t->>'raw_text', inci_normalize(t->>'raw_text'),
      (t->>'suggested_ingredient_id')::uuid, t->>'suggestion_source', (t->>'confidence')::real, t->'evidence');
  END LOOP;
  IF p_duplicate_product_id IS NOT NULL THEN
    INSERT INTO audit_log(entity_type, entity_id, action, "after") VALUES ('submission', p_id, 'suggest_duplicate', jsonb_build_object('product_id', p_duplicate_product_id));
  END IF;
  UPDATE submissions SET status = 'ready' WHERE id = p_id;
  UPDATE submission_jobs SET locked_at = NULL, llm_batch_id = NULL WHERE submission_id = p_id;
END;
$$;

CREATE FUNCTION fail_submission_job(p_id uuid, p_locked_at timestamptz, p_error text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  UPDATE submission_jobs SET locked_at = NULL, last_error = p_error, llm_batch_id = NULL
  WHERE submission_id = p_id AND locked_at = p_locked_at;
  RETURN FOUND;
END;
$$;

CREATE FUNCTION prepare_submission_photos(p_id uuid)
RETURNS TABLE(source_bucket text, source_path text, destination_bucket text, destination_path text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  PERFORM require_glowly_curator();
  RETURN QUERY SELECT 'product-submission-photos'::text, p.storage_path, 'product-images'::text,
    p_id::text || '/' || p.sort_order::text || '.jpg' FROM submission_photos p
    JOIN submissions s ON s.id = p.submission_id WHERE s.id = p_id AND s.status = 'ready' ORDER BY p.sort_order;
END;
$$;

CREATE FUNCTION approve_submission(p_id uuid, p_tokens jsonb, p_brand_id uuid DEFAULT NULL, p_product_id uuid DEFAULT NULL,
  p_reason text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); s submissions; v_brand uuid; v_product uuid; v_formula uuid;
  v_version int; t jsonb; tok submission_tokens; v_ingredient uuid; v_name text; p record;
BEGIN
  SELECT * INTO STRICT s FROM submissions WHERE id = p_id FOR UPDATE;
  IF s.status <> 'ready' THEN RAISE EXCEPTION 'submission must be ready'; END IF;
  IF jsonb_typeof(p_tokens) <> 'array' OR jsonb_array_length(p_tokens) <> (SELECT count(*) FROM submission_tokens WHERE submission_id = p_id)
    OR (SELECT count(DISTINCT (x->>'position')::int) FROM jsonb_array_elements(p_tokens) x) <> jsonb_array_length(p_tokens) THEN
    RAISE EXCEPTION 'review every token exactly once';
  END IF;
  v_product := coalesce(p_product_id, s.product_id);
  IF v_product IS NOT NULL THEN
    SELECT brand_id INTO STRICT v_brand FROM products WHERE id = v_product FOR UPDATE;
    IF p_brand_id IS NOT NULL AND p_brand_id <> v_brand THEN RAISE EXCEPTION 'product brand mismatch'; END IF;
  ELSE
    v_brand := p_brand_id;
    IF v_brand IS NULL THEN
      INSERT INTO brands(name) VALUES (s.brand_name) ON CONFLICT (lower(name)) DO UPDATE SET name = brands.name RETURNING id INTO v_brand;
    END IF;
    INSERT INTO products(brand_id, name) VALUES (v_brand, s.product_name)
      ON CONFLICT (brand_id, lower(name)) DO UPDATE SET name = products.name RETURNING id INTO v_product;
    PERFORM 1 FROM products WHERE id = v_product FOR UPDATE;
  END IF;
  SELECT coalesce(max(version), 0) + 1 INTO v_version FROM product_formulas WHERE product_id = v_product;
  UPDATE product_formulas SET is_current = false WHERE product_id = v_product AND is_current;
  INSERT INTO product_formulas(product_id, version, is_current, submission_id, approved_by, approved_at)
    VALUES (v_product, v_version, true, p_id, v_actor, now()) RETURNING id INTO v_formula;
  FOR t IN SELECT value FROM jsonb_array_elements(p_tokens) LOOP
    SELECT * INTO STRICT tok FROM submission_tokens WHERE submission_id = p_id AND position = (t->>'position')::int;
    IF t->>'resolution' IS NULL OR t->>'resolution' NOT IN ('matched','new','junk') THEN RAISE EXCEPTION 'resolve every token'; END IF;
    v_ingredient := NULL;
    IF t->>'resolution' = 'matched' THEN
      v_ingredient := (t->>'ingredient_id')::uuid;
      PERFORM 1 FROM ingredients WHERE id = v_ingredient AND merged_into_id IS NULL FOR UPDATE;
      IF NOT FOUND THEN RAISE EXCEPTION 'choose an active ingredient'; END IF;
    ELSIF t->>'resolution' = 'new' THEN
      v_name := btrim(coalesce(t->>'inci_name', tok.raw_text));
      INSERT INTO ingredients(inci_name) VALUES (v_name) RETURNING id INTO v_ingredient;
    END IF;
    UPDATE submission_tokens SET ingredient_id = v_ingredient, resolution = t->>'resolution'
      WHERE submission_id = p_id AND position = tok.position;
    IF t->>'resolution' <> 'junk' THEN
      INSERT INTO product_ingredients(formula_id, position, raw_text, ingredient_id, is_optional)
        VALUES (v_formula, tok.position, tok.raw_text, v_ingredient, coalesce((t->>'is_optional')::boolean, (tok.evidence->>'is_optional')::boolean, false));
      IF inci_normalize(tok.raw_text) <> (SELECT inci_normalize(inci_name) FROM ingredients WHERE id = v_ingredient) THEN
        INSERT INTO ingredient_aliases(ingredient_id, alias, alias_normalized) VALUES (v_ingredient, tok.raw_text, inci_normalize(tok.raw_text)) ON CONFLICT DO NOTHING;
      END IF;
    END IF;
  END LOOP;
  IF NOT EXISTS (SELECT 1 FROM product_ingredients WHERE formula_id = v_formula) THEN RAISE EXCEPTION 'formula requires at least one ingredient'; END IF;
  FOR p IN SELECT * FROM submission_photos WHERE submission_id = p_id LOOP
    IF NOT EXISTS (SELECT 1 FROM storage.objects dst JOIN storage.objects src
      ON src.bucket_id = 'product-submission-photos' AND src.name = p.storage_path
      WHERE dst.bucket_id = 'product-images' AND dst.name = p_id::text || '/' || p.sort_order::text || '.jpg'
        AND dst.metadata->>'size' = src.metadata->>'size'
        AND dst.metadata->>'mimetype' = src.metadata->>'mimetype') THEN
      RAISE EXCEPTION 'copy approved photos through Storage API before approval';
    END IF;
    INSERT INTO product_images(product_id, storage_path, sort_order, uploaded_by)
      VALUES (v_product, p_id::text || '/' || p.sort_order::text || '.jpg', p.sort_order, s.submitted_by);
  END LOOP;
  UPDATE submissions SET status = 'approved', product_id = v_product, reviewed_by = v_actor, reviewed_at = now() WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('submission', p_id, 'approve', to_jsonb(s), jsonb_build_object('product_id', v_product, 'formula_id', v_formula, 'tokens', p_tokens), v_actor, p_reason);
  RETURN v_product;
END;
$$;

CREATE FUNCTION decide_submission(p_id uuid, p_status text, p_product_id uuid DEFAULT NULL, p_reason text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); s submissions;
BEGIN
  SELECT * INTO STRICT s FROM submissions WHERE id = p_id FOR UPDATE;
  IF s.status NOT IN ('pending','ready') THEN RAISE EXCEPTION 'submission already reviewed'; END IF;
  IF p_status IS NULL OR p_status NOT IN ('duplicate','rejected') THEN RAISE EXCEPTION 'invalid review decision'; END IF;
  IF p_status = 'duplicate' AND p_product_id IS NULL THEN RAISE EXCEPTION 'duplicate requires existing product'; END IF;
  IF p_status = 'rejected' AND coalesce(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'rejection requires reason'; END IF;
  UPDATE submissions SET status = p_status, product_id = coalesce(p_product_id, product_id), reject_reason = CASE WHEN p_status = 'rejected' THEN p_reason END,
    reviewed_by = v_actor, reviewed_at = now() WHERE id = p_id;
  UPDATE submission_jobs SET locked_at = NULL WHERE submission_id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('submission', p_id, p_status, to_jsonb(s), jsonb_build_object('product_id', p_product_id), v_actor, p_reason);
END;
$$;

CREATE FUNCTION verify_ingredient(p_id uuid, p_source_url text, p_inci_name text DEFAULT NULL,
  p_cosing_ref_no text DEFAULT NULL, p_automatic boolean DEFAULT false) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid; v_source uuid; i ingredients;
BEGIN
  IF p_automatic THEN
    IF coalesce(auth.role(), '') <> 'service_role' THEN RAISE EXCEPTION 'worker authentication required' USING ERRCODE = '42501'; END IF;
    IF p_source_url IS NULL OR p_source_url !~ '^https://ec\.europa\.eu/growth/tools-databases/cosing/details/[0-9]+$'
      OR p_cosing_ref_no IS NULL OR p_source_url <> 'https://ec.europa.eu/growth/tools-databases/cosing/details/' || p_cosing_ref_no OR p_inci_name IS NULL THEN RAISE EXCEPTION 'official CosIng evidence required'; END IF;
  ELSE v_actor := require_glowly_curator();
  END IF;
  SELECT * INTO STRICT i FROM ingredients WHERE id = p_id FOR UPDATE;
  IF i.merged_into_id IS NOT NULL THEN RAISE EXCEPTION 'ingredient is merged'; END IF;
  IF p_automatic AND lower(btrim(i.inci_name)) <> lower(btrim(p_inci_name)) THEN RAISE EXCEPTION 'exact CosIng name required'; END IF;
  INSERT INTO sources(url) VALUES (p_source_url) ON CONFLICT (url) DO UPDATE SET url = excluded.url RETURNING id INTO v_source;
  INSERT INTO ingredient_sources VALUES (p_id, v_source, 'existence') ON CONFLICT DO NOTHING;
  UPDATE ingredients SET verified_at = now(), verified_by = v_actor, cosing_ref_no = coalesce(p_cosing_ref_no, cosing_ref_no),
    inci_name = coalesce(p_inci_name, inci_name) WHERE id = p_id;
  INSERT INTO ingredient_aliases(ingredient_id, alias, alias_normalized) VALUES (p_id, i.inci_name, inci_normalize(i.inci_name)) ON CONFLICT DO NOTHING;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor)
    VALUES ('ingredient', p_id, 'verify', to_jsonb(i), jsonb_build_object('source_url', p_source_url, 'automatic', p_automatic), v_actor);
END;
$$;

CREATE FUNCTION merge_ingredient(p_source uuid, p_target uuid, p_reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); i ingredients;
BEGIN
  IF p_source = p_target OR coalesce(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'distinct ingredients and reason required'; END IF;
  PERFORM 1 FROM ingredients WHERE id IN (p_source, p_target) ORDER BY id FOR UPDATE;
  SELECT * INTO STRICT i FROM ingredients WHERE id = p_source;
  IF i.merged_into_id IS NOT NULL OR NOT EXISTS (SELECT 1 FROM ingredients WHERE id = p_target AND merged_into_id IS NULL) THEN RAISE EXCEPTION 'choose active ingredients'; END IF;
  UPDATE product_ingredients SET ingredient_id = p_target WHERE ingredient_id = p_source;
  UPDATE submission_tokens SET ingredient_id = p_target WHERE ingredient_id = p_source;
  UPDATE submission_tokens SET suggested_ingredient_id = p_target WHERE suggested_ingredient_id = p_source;
  INSERT INTO ingredient_aliases(ingredient_id, alias, alias_normalized)
    SELECT p_target, alias, alias_normalized FROM ingredient_aliases WHERE ingredient_id = p_source ON CONFLICT DO NOTHING;
  DELETE FROM ingredient_aliases WHERE ingredient_id = p_source;
  INSERT INTO ingredient_aliases(ingredient_id, alias, alias_normalized) VALUES (p_target, i.inci_name, inci_normalize(i.inci_name)) ON CONFLICT DO NOTHING;
  UPDATE ingredients SET merged_into_id = p_target WHERE id = p_source;
  UPDATE ingredients SET merged_into_id = p_target WHERE merged_into_id = p_source;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_source, 'merge', to_jsonb(i), jsonb_build_object('merged_into_id', p_target), v_actor, p_reason);
END;
$$;

CREATE FUNCTION create_ingredient_draft(p_ingredient_id uuid, p_proposal jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid; v_id uuid; item jsonb;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN v_actor := require_glowly_curator(); END IF;
  PERFORM 1 FROM ingredients WHERE id = p_ingredient_id AND verified_at IS NOT NULL AND merged_into_id IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'draft requires verified active ingredient'; END IF;
  IF jsonb_typeof(p_proposal) <> 'array' OR jsonb_array_length(p_proposal) = 0 THEN RAISE EXCEPTION 'proposal items required'; END IF;
  FOR item IN SELECT value FROM jsonb_array_elements(p_proposal) LOOP
    IF coalesce(item->>'source_url', '') !~ '^https?://[^/[:space:]]+(/[^[:space:]]*)?$' THEN RAISE EXCEPTION 'each draft item requires source_url'; END IF;
  END LOOP;
  IF v_actor IS NULL AND EXISTS (SELECT 1 FROM ingredient_drafts WHERE ingredient_id = p_ingredient_id AND status = 'pending') THEN RETURN NULL; END IF;
  INSERT INTO ingredient_drafts(ingredient_id, proposal, created_by) VALUES (p_ingredient_id, p_proposal, v_actor) RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

CREATE FUNCTION publish_ingredient_draft(p_id uuid, p_items jsonb DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); d ingredient_drafts; item jsonb; v_source uuid; v_ref uuid; v_supports text; v_items jsonb;
BEGIN
  SELECT * INTO STRICT d FROM ingredient_drafts WHERE id = p_id FOR UPDATE;
  IF d.status <> 'pending' THEN RAISE EXCEPTION 'draft is not pending'; END IF;
  PERFORM 1 FROM ingredients WHERE id = d.ingredient_id AND verified_at IS NOT NULL AND merged_into_id IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'publish requires verified active ingredient'; END IF;
  v_items := coalesce(p_items, d.proposal);
  IF jsonb_typeof(v_items) <> 'array' OR jsonb_array_length(v_items) = 0 THEN RAISE EXCEPTION 'accepted items required'; END IF;
  FOR item IN SELECT value FROM jsonb_array_elements(v_items) LOOP
    INSERT INTO sources(url, title) VALUES (item->>'source_url', item->>'source_title')
      ON CONFLICT (url) DO UPDATE SET title = coalesce(excluded.title, sources.title) RETURNING id INTO v_source;
    CASE item->>'kind'
      WHEN 'rating', 'summary' THEN
        INSERT INTO ingredient_profiles(ingredient_id, rating, summary, source_id, reviewed_by, reviewed_at)
          VALUES (d.ingredient_id, coalesce(item->>'rating', (SELECT rating FROM ingredient_profiles WHERE ingredient_id = d.ingredient_id), 'unrated'),
            coalesce(item->>'summary', (SELECT summary FROM ingredient_profiles WHERE ingredient_id = d.ingredient_id)), v_source, v_actor, now())
          ON CONFLICT (ingredient_id) DO UPDATE SET rating = excluded.rating, summary = excluded.summary,
            source_id = excluded.source_id, reviewed_by = excluded.reviewed_by, reviewed_at = excluded.reviewed_at;
        v_supports := 'rating';
      WHEN 'function' THEN
        INSERT INTO functions(code, label, description) VALUES (item->>'code', item->>'label', item->>'description')
          ON CONFLICT (code) DO UPDATE SET code = excluded.code RETURNING id INTO v_ref;
        INSERT INTO ingredient_functions VALUES (d.ingredient_id, v_ref, v_source)
          ON CONFLICT (ingredient_id, function_id) DO UPDATE SET source_id = excluded.source_id;
        v_supports := 'function';
      WHEN 'tag' THEN
        INSERT INTO tags(type, label) VALUES (item->>'type', item->>'label')
          ON CONFLICT (type, label) DO UPDATE SET label = excluded.label RETURNING id INTO v_ref;
        INSERT INTO ingredient_tags VALUES (d.ingredient_id, v_ref, v_source)
          ON CONFLICT (ingredient_id, tag_id) DO UPDATE SET source_id = excluded.source_id;
        v_supports := 'rating';
      WHEN 'quick_fact', 'tip', 'note' THEN
        INSERT INTO ingredient_notes(ingredient_id, kind, body, sort_order, source_id)
          VALUES (d.ingredient_id, CASE item->>'kind' WHEN 'tip' THEN 'usage_tip' WHEN 'note' THEN item->>'note_kind' ELSE 'quick_fact' END,
            item->>'body', coalesce((item->>'sort_order')::int, 0), v_source);
        v_supports := 'rating';
      WHEN 'warning' THEN
        INSERT INTO ingredient_warnings(ingredient_id, kind, scope, severity, message, source_id)
          VALUES (d.ingredient_id, item->>'warning_kind', item->>'scope', item->>'severity', item->>'message', v_source);
        v_supports := 'rating';
      WHEN 'regulation' THEN
        INSERT INTO ingredient_regulations(ingredient_id, authority, status, annex_ref, max_concentration, conditions, source_id, checked_at)
          VALUES (d.ingredient_id, item->>'authority', item->>'status', item->>'annex_ref', item->>'max_concentration',
            item->>'conditions', v_source, (item->>'checked_at')::date);
        v_supports := 'regulation';
      ELSE RAISE EXCEPTION 'unknown proposal item kind';
    END CASE;
    INSERT INTO ingredient_sources VALUES (d.ingredient_id, v_source, v_supports) ON CONFLICT DO NOTHING;
  END LOOP;
  UPDATE ingredient_drafts SET status = 'published', proposal = v_items, reviewed_by = v_actor, reviewed_at = now() WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor)
    VALUES ('ingredient', d.ingredient_id, 'publish_draft', to_jsonb(d), jsonb_build_object('draft_id', p_id, 'items', v_items), v_actor);
END;
$$;

CREATE FUNCTION discard_ingredient_draft(p_id uuid, p_reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator();
BEGIN
  UPDATE ingredient_drafts SET status = 'discarded', reviewed_by = v_actor, reviewed_at = now() WHERE id = p_id AND status = 'pending';
  IF NOT FOUND THEN RAISE EXCEPTION 'pending draft required'; END IF;
  INSERT INTO audit_log(entity_type, entity_id, action, actor, reason) VALUES ('ingredient_draft', p_id, 'discard', v_actor, p_reason);
END;
$$;

CREATE FUNCTION ingredient_work_queue(p_verified boolean DEFAULT false, p_limit int DEFAULT 25)
RETURNS TABLE(ingredient_id uuid, inci_name text, usage_count bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT i.id, i.inci_name, count(pi.ingredient_id) FROM ingredients i
    LEFT JOIN product_ingredients pi ON pi.ingredient_id = i.id
    WHERE i.merged_into_id IS NULL AND (i.verified_at IS NOT NULL) = p_verified
      AND NOT EXISTS (SELECT 1 FROM ingredient_profiles p WHERE p.ingredient_id = i.id)
      AND (NOT p_verified OR NOT EXISTS (SELECT 1 FROM ingredient_drafts d WHERE d.ingredient_id = i.id AND d.status = 'pending'))
    GROUP BY i.id ORDER BY count(pi.ingredient_id) DESC, i.created_at, i.id LIMIT least(greatest(p_limit, 1), 100);
$$;

CREATE FUNCTION search_ingredient_catalog(p_query text, p_limit int DEFAULT 10)
RETURNS TABLE(ingredient_id uuid, inci_name text, match_source text, confidence real)
LANGUAGE sql STABLE SET search_path = public, extensions, pg_temp AS $$
  WITH candidates AS (
    SELECT i.id, i.inci_name,
      CASE WHEN inci_normalize(i.inci_name) = inci_normalize(p_query) THEN 'exact'
        WHEN EXISTS (SELECT 1 FROM ingredient_aliases a WHERE a.ingredient_id = i.id AND a.alias_normalized = inci_normalize(p_query)) THEN 'alias'
        ELSE 'fuzzy' END AS match_source,
      CASE WHEN inci_normalize(i.inci_name) = inci_normalize(p_query) THEN 1::real
        WHEN EXISTS (SELECT 1 FROM ingredient_aliases a WHERE a.ingredient_id = i.id AND a.alias_normalized = inci_normalize(p_query)) THEN 0.99::real
        ELSE similarity(inci_normalize(i.inci_name), inci_normalize(p_query)) END AS confidence
    FROM ingredients i WHERE i.merged_into_id IS NULL AND btrim(p_query) <> ''
  ) SELECT id, candidates.inci_name, candidates.match_source, candidates.confidence FROM candidates
    WHERE candidates.confidence > 0.2 ORDER BY candidates.confidence DESC, candidates.inci_name, id LIMIT least(greatest(p_limit, 1), 100);
$$;

CREATE FUNCTION match_ingredients(p_names text[])
RETURNS TABLE("position" int, raw_text text, ingredient_id uuid, inci_name text, match_source text, confidence real)
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  SELECT (n.ordinality - 1)::int, n.name, m.* FROM unnest(p_names[1:500]) WITH ORDINALITY n(name, ordinality)
    LEFT JOIN LATERAL search_ingredient_catalog(n.name, 5) m ON true;
$$;

CREATE FUNCTION find_duplicate_formula(p_brand_name text, p_product_name text, p_tokens text[])
RETURNS uuid LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  SELECT p.id FROM products p JOIN brands b ON b.id = p.brand_id JOIN product_formulas f ON f.product_id = p.id AND f.is_current
    WHERE lower(b.name) = lower(btrim(p_brand_name)) AND lower(p.name) = lower(btrim(p_product_name))
      AND (SELECT array_agg(inci_normalize(pi.raw_text) ORDER BY pi.position) FROM product_ingredients pi WHERE pi.formula_id = f.id)
        = ARRAY(SELECT inci_normalize(x) FROM unnest(p_tokens) x)
    LIMIT 1;
$$;

CREATE FUNCTION list_submission_purge_candidates(purge_days int DEFAULT 14)
RETURNS SETOF jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF purge_days < 1 OR purge_days IS NULL THEN RAISE EXCEPTION 'purge_days must be positive'; END IF;
  RETURN QUERY SELECT to_jsonb(s) || jsonb_build_object('photos', coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY p.sort_order)
    FROM submission_photos p WHERE p.submission_id = s.id), '[]'::jsonb))
    FROM submissions s WHERE s.status IN ('rejected','duplicate') AND coalesce(s.reviewed_at, s.created_at) < now() - make_interval(days => purge_days)
    ORDER BY coalesce(s.reviewed_at, s.created_at), s.id LIMIT 100;
END;
$$;

CREATE FUNCTION purge_submission(p_id uuid, purge_days int DEFAULT 14) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF purge_days < 1 OR purge_days IS NULL THEN RAISE EXCEPTION 'purge_days must be positive'; END IF;
  PERFORM 1 FROM submissions s WHERE id = p_id AND status IN ('rejected','duplicate')
    AND coalesce(reviewed_at, created_at) < now() - make_interval(days => purge_days) FOR UPDATE;
  IF NOT FOUND THEN RETURN false; END IF;
  IF EXISTS (SELECT 1 FROM submission_photos p JOIN storage.objects o ON o.bucket_id = 'product-submission-photos'
    AND o.name = p.storage_path WHERE p.submission_id = p_id) THEN RAISE EXCEPTION 'delete Storage photos before submission rows'; END IF;
  DELETE FROM submissions WHERE id = p_id;
  RETURN true;
END;
$$;

DO $$
DECLARE f record;
BEGIN
  FOR f IN SELECT p.oid::regprocedure AS signature FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = ANY (ARRAY[
      'require_glowly_curator','enforce_ingredient_verification','enforce_verified_profile','protect_profile_verification',
      'normalize_ingredient_alias','submit_submission','claim_submission_jobs','finish_submission_job','fail_submission_job',
      'prepare_submission_photos','approve_submission','decide_submission','verify_ingredient','merge_ingredient',
      'create_ingredient_draft','publish_ingredient_draft','discard_ingredient_draft','ingredient_work_queue',
      'search_ingredient_catalog','match_ingredients','find_duplicate_formula','list_submission_purge_candidates','purge_submission']) LOOP
    EXECUTE 'REVOKE ALL ON FUNCTION ' || f.signature || ' FROM PUBLIC, anon, authenticated, service_role';
  END LOOP;
END;
$$;
GRANT EXECUTE ON FUNCTION submit_submission(text,text,text,uuid,jsonb,text) TO authenticated;
GRANT EXECUTE ON FUNCTION search_ingredient_catalog(text,int), match_ingredients(text[]) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION claim_submission_jobs(int,int,int), finish_submission_job(uuid,timestamptz,jsonb,uuid),
  fail_submission_job(uuid,timestamptz,text), find_duplicate_formula(text,text,text[]), list_submission_purge_candidates(int),
  purge_submission(uuid,int) TO service_role;
GRANT EXECUTE ON FUNCTION verify_ingredient(uuid,text,text,text,boolean), create_ingredient_draft(uuid,jsonb), ingredient_work_queue(boolean,int) TO service_role, authenticated;
GRANT EXECUTE ON FUNCTION prepare_submission_photos(uuid), approve_submission(uuid,jsonb,uuid,uuid,text),
  decide_submission(uuid,text,uuid,text), merge_ingredient(uuid,uuid,text), publish_ingredient_draft(uuid,jsonb),
  discard_ingredient_draft(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION require_glowly_curator() TO authenticated;

GRANT SELECT ON submissions TO authenticated;
CREATE POLICY curator_read ON submissions FOR SELECT TO authenticated USING ((SELECT auth.jwt()->'app_metadata'->>'glowly_curator') = 'true');
GRANT SELECT ON submission_photos TO authenticated;
CREATE POLICY curator_read ON submission_photos FOR SELECT TO authenticated USING ((SELECT auth.jwt()->'app_metadata'->>'glowly_curator') = 'true');
GRANT SELECT ON submission_jobs TO authenticated;
CREATE POLICY curator_read ON submission_jobs FOR SELECT TO authenticated USING ((SELECT auth.jwt()->'app_metadata'->>'glowly_curator') = 'true');
GRANT SELECT ON submission_tokens TO authenticated;
CREATE POLICY curator_read ON submission_tokens FOR SELECT TO authenticated USING ((SELECT auth.jwt()->'app_metadata'->>'glowly_curator') = 'true');
GRANT SELECT ON audit_log TO authenticated;
CREATE POLICY curator_read ON audit_log FOR SELECT TO authenticated USING ((SELECT auth.jwt()->'app_metadata'->>'glowly_curator') = 'true');
GRANT SELECT ON ingredient_drafts TO authenticated;
CREATE POLICY curator_read ON ingredient_drafts FOR SELECT TO authenticated USING ((SELECT auth.jwt()->'app_metadata'->>'glowly_curator') = 'true');

CREATE FUNCTION cached_cosing_lookup(p_name text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT "after" FROM audit_log WHERE entity_type = 'cosing_lookup' AND action = 'checked'
    AND lower(btrim("after"->>'name')) = lower(btrim(p_name)) ORDER BY created_at DESC, id DESC LIMIT 1;
$$;
CREATE FUNCTION record_cosing_lookup(p_name text, p_result jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF coalesce(btrim(p_name), '') = '' THEN RAISE EXCEPTION 'lookup name required'; END IF;
  INSERT INTO audit_log(entity_type, entity_id, action, "after")
    VALUES ('cosing_lookup', gen_random_uuid(), 'checked', jsonb_build_object('name', p_name, 'result', p_result));
END;
$$;
REVOKE ALL ON FUNCTION cached_cosing_lookup(text), record_cosing_lookup(text,jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION cached_cosing_lookup(text), record_cosing_lookup(text,jsonb) TO service_role;
