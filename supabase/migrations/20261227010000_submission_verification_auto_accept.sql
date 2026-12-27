ALTER TABLE public.submissions
  ADD COLUMN check_status text NOT NULL DEFAULT 'unchecked' CHECK (check_status IN ('unchecked','clean','flagged')),
  ADD COLUMN check_flags jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(check_flags) = 'array'),
  ADD COLUMN checked_at timestamptz,
  ADD COLUMN flags_acknowledged_at timestamptz,
  ADD COLUMN flags_acknowledged_by uuid REFERENCES auth.users(id) ON DELETE SET NULL;

ALTER TABLE public.ingredients ADD COLUMN origin_submission_id uuid REFERENCES public.submissions(id) ON DELETE SET NULL;

CREATE FUNCTION submission_flags_changed() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF NEW.check_flags IS DISTINCT FROM OLD.check_flags THEN
    NEW.flags_acknowledged_at := NULL;
    NEW.flags_acknowledged_by := NULL;
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER submissions_flags_changed BEFORE UPDATE ON submissions
FOR EACH ROW EXECUTE FUNCTION submission_flags_changed();

CREATE FUNCTION acknowledge_submission_flags(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator();
BEGIN
  UPDATE submissions SET flags_acknowledged_at = now(), flags_acknowledged_by = v_actor
    WHERE id = p_id AND status = 'ready' AND check_status = 'flagged';
  IF NOT FOUND THEN RAISE EXCEPTION 'ready flagged submission required'; END IF;
  INSERT INTO audit_log(entity_type, entity_id, action, actor)
    VALUES ('submission', p_id, 'acknowledge_flags', v_actor);
END;
$$;
REVOKE ALL ON FUNCTION acknowledge_submission_flags(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION acknowledge_submission_flags(uuid) TO authenticated;

CREATE FUNCTION apply_submission_approval(p_actor uuid, p_id uuid, p_tokens jsonb, p_brand_id uuid DEFAULT NULL, p_product_id uuid DEFAULT NULL,
  p_reason text DEFAULT NULL, p_brand_name text DEFAULT NULL, p_product_name text DEFAULT NULL, p_barcode text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := p_actor; s submissions; v_brand uuid; v_product uuid; v_formula uuid;
  v_version int; t jsonb; tok submission_tokens; v_ingredient uuid; v_name text; v_matches uuid[]; p record;
BEGIN
  IF p_brand_id IS NOT NULL AND p_brand_name IS NOT NULL THEN RAISE EXCEPTION 'choose brand id or brand name, not both'; END IF;
  IF p_brand_name IS NOT NULL AND btrim(p_brand_name) = '' THEN RAISE EXCEPTION 'brand name required'; END IF;
  SELECT * INTO STRICT s FROM submissions WHERE id = p_id FOR UPDATE;
  IF s.status <> 'ready' THEN RAISE EXCEPTION 'submission must be ready'; END IF;
  IF s.check_status = 'flagged' AND s.flags_acknowledged_at IS NULL THEN
    RAISE EXCEPTION 'Acknowledge submission flags before approval';
  END IF;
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
      INSERT INTO brands(name) VALUES (btrim(coalesce(p_brand_name, s.brand_name))) ON CONFLICT (lower(name)) DO UPDATE SET name = brands.name RETURNING id INTO v_brand;
    END IF;
    INSERT INTO products(brand_id, name) VALUES (v_brand, s.product_name)
      ON CONFLICT (brand_id, lower(name)) DO UPDATE SET name = products.name RETURNING id INTO v_product;
    PERFORM 1 FROM products WHERE id = v_product FOR UPDATE;
  END IF;
  IF p_product_name IS NOT NULL OR p_barcode IS NOT NULL THEN
    PERFORM update_product(v_product, v_brand, coalesce(p_product_name, (SELECT name FROM products WHERE id = v_product)),
      coalesce(p_barcode, (SELECT barcode FROM products WHERE id = v_product)));
  END IF;
  SELECT coalesce(max(version), 0) + 1 INTO v_version FROM product_formulas WHERE product_id = v_product;
  UPDATE product_formulas SET is_current = false WHERE product_id = v_product AND is_current;
  INSERT INTO product_formulas(product_id, version, is_current, submission_id, approved_by, approved_at)
    VALUES (v_product, v_version, true, p_id, v_actor, now()) RETURNING id INTO v_formula;
  FOR t IN SELECT value FROM jsonb_array_elements(p_tokens) ORDER BY (value->>'position')::int LOOP
    SELECT * INTO STRICT tok FROM submission_tokens WHERE submission_id = p_id AND position = (t->>'position')::int;
    IF t->>'resolution' IS NULL OR t->>'resolution' NOT IN ('matched','new','junk') THEN RAISE EXCEPTION 'resolve every token'; END IF;
    v_ingredient := NULL;
    IF t->>'resolution' = 'matched' THEN
      v_ingredient := (t->>'ingredient_id')::uuid;
      PERFORM 1 FROM ingredients WHERE id = v_ingredient AND merged_into_id IS NULL FOR UPDATE;
      IF NOT FOUND THEN RAISE EXCEPTION 'choose an active ingredient'; END IF;
    ELSIF t->>'resolution' = 'new' THEN
      v_name := btrim(coalesce(t->>'inci_name', tok.raw_text));
      PERFORM pg_advisory_xact_lock(hashtextextended(inci_normalize(v_name), 0));
      SELECT id INTO v_ingredient FROM ingredients WHERE merged_into_id IS NULL
        AND inci_normalize(inci_name) = inci_normalize(v_name) ORDER BY id LIMIT 1;
      IF v_ingredient IS NULL THEN
        SELECT array_agg(DISTINCT i.id ORDER BY i.id) INTO v_matches FROM ingredient_aliases a JOIN ingredients i ON i.id = a.ingredient_id
          WHERE i.merged_into_id IS NULL AND a.alias_normalized = inci_normalize(v_name);
        IF cardinality(v_matches) > 1 THEN RAISE EXCEPTION 'Ingredient alias is ambiguous; choose an existing match'; END IF;
        v_ingredient := v_matches[1];
      END IF;
      IF v_ingredient IS NULL THEN
        INSERT INTO ingredients(inci_name, origin_submission_id) VALUES (v_name, p_id) RETURNING id INTO v_ingredient;
      ELSE
        t := jsonb_set(t, '{resolution}', '"matched"');
      END IF;
    END IF;
    UPDATE submission_tokens SET ingredient_id = v_ingredient, resolution = t->>'resolution'
      WHERE submission_id = p_id AND position = tok.position;
    IF t->>'resolution' <> 'junk' THEN
      INSERT INTO product_ingredients(formula_id, position, raw_text, ingredient_id, is_optional)
        VALUES (v_formula, tok.position, tok.raw_text, v_ingredient, coalesce((t->>'is_optional')::boolean, (tok.evidence->>'is_optional')::boolean, false));
      IF inci_normalize(tok.raw_text) <> (SELECT inci_normalize(inci_name) FROM ingredients WHERE id = v_ingredient)
        AND position('%' in tok.raw_text) = 0 THEN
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
REVOKE ALL ON FUNCTION apply_submission_approval(uuid,uuid,jsonb,uuid,uuid,text,text,text,text) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION approve_submission(p_id uuid, p_tokens jsonb, p_brand_id uuid DEFAULT NULL, p_product_id uuid DEFAULT NULL,
  p_reason text DEFAULT NULL, p_brand_name text DEFAULT NULL, p_product_name text DEFAULT NULL, p_barcode text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  RETURN apply_submission_approval(require_glowly_curator(), p_id, p_tokens, p_brand_id, p_product_id,
    p_reason, p_brand_name, p_product_name, p_barcode);
END;
$$;
REVOKE ALL ON FUNCTION approve_submission(uuid,jsonb,uuid,uuid,text,text,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION approve_submission(uuid,jsonb,uuid,uuid,text,text,text,text) TO authenticated;

CREATE FUNCTION submission_check_flags(p_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
WITH tokens AS (
  SELECT *, inci_normalize(raw_text) AS name FROM submission_tokens WHERE submission_id = p_id
), counts AS (
  SELECT count(*) AS total, count(*) FILTER (WHERE ingredient_id IS NULL AND evidence->'cosing_record' IS NULL) AS unmatched FROM tokens
), flags AS (
  SELECT 'too_few_tokens' AS code, 'high' AS severity, 'Fewer than three ingredient tokens.' AS message, '[]'::jsonb AS token_positions FROM counts WHERE total < 3
  UNION ALL SELECT 'too_many_tokens','medium','More than eighty ingredient tokens.','[]' FROM counts WHERE total > 80
  UNION ALL SELECT 'low_match_rate','medium','More than half of the tokens lack catalog or CosIng matches.','[]' FROM counts WHERE unmatched > total * 0.5
  UNION ALL SELECT 'prose_token','high','Token looks like a sentence: ' || raw_text,jsonb_build_array(position) FROM tokens
    WHERE raw_text ~* '\m(apply|avoid|rinse|massage|keep|contains|please|your|this product)\M' OR raw_text ~ '[.!?][[:space:]]+[A-Za-z]'
  UNION ALL SELECT 'header_or_footer_text','medium','Label header or footer remains: ' || raw_text,jsonb_build_array(position) FROM tokens
    WHERE raw_text ~* '\m(directions|warnings|distributed by|how to use|manufactured by|made in|ingredients|caution|for external use|storage|www)\M'
  UNION ALL SELECT 'noise_token','medium','Token contains mostly numbers or symbols: ' || raw_text,jsonb_build_array(position) FROM tokens
    WHERE raw_text !~ '[[:alpha:]]' OR length(regexp_replace(raw_text, '[[:alnum:][:space:]]', '', 'g')) > length(raw_text) * 0.5
  UNION ALL SELECT 'unbalanced_parens','low','Unbalanced parentheses: ' || raw_text,jsonb_build_array(position) FROM tokens
    WHERE length(raw_text)-length(replace(raw_text,'(','')) <> length(raw_text)-length(replace(raw_text,')',''))
      OR raw_text ~ '^[^(]*\)'
  UNION ALL SELECT 'duplicate_token','low','Repeated ingredient token: ' || min(raw_text),jsonb_agg(position ORDER BY position) FROM tokens GROUP BY name HAVING count(*) > 1
  UNION ALL SELECT 'llm_match','low','Match suggested only by an LLM: ' || raw_text,jsonb_build_array(position) FROM tokens WHERE suggestion_source = 'llm'
  UNION ALL SELECT 'possible_glued_token','medium','Possible fuzzy or joined ingredient token: ' || raw_text,jsonb_build_array(position) FROM tokens
    WHERE suggestion_source IN ('fuzzy','trigram') OR (evidence->>'catalog_match_source' = 'fuzzy' AND evidence->'cosing_record' IS NULL AND ingredient_id IS NULL) OR (ingredient_id IS NULL AND evidence->'cosing_record' IS NULL AND raw_text ~ '[a-z][A-Z]')
  UNION ALL SELECT 'known_product_mismatch','high','Ingredient list differs from a similar product in the catalog.','[]'
    WHERE EXISTS (
      SELECT 1 FROM submissions s JOIN brands b ON lower(b.name) = lower(s.brand_name)
      JOIN products p ON p.brand_id = b.id JOIN product_formulas f ON f.product_id = p.id AND f.is_current
      WHERE s.id = p_id AND (inci_normalize(p.name) = inci_normalize(s.product_name)
        OR similarity(lower(p.name),lower(s.product_name)) >= 0.65)
      AND (SELECT count(DISTINCT inci_normalize(pi.raw_text)) FROM product_ingredients pi WHERE pi.formula_id = f.id) > 0
      AND (SELECT count(DISTINCT inci_normalize(pi.raw_text)) FROM product_ingredients pi WHERE pi.formula_id = f.id
        AND (inci_normalize(pi.raw_text) IN (SELECT name FROM tokens) OR pi.ingredient_id IN (SELECT ingredient_id FROM tokens)))::numeric
        / greatest((SELECT total FROM counts), (SELECT count(DISTINCT inci_normalize(pi.raw_text)) FROM product_ingredients pi WHERE pi.formula_id = f.id)) < 0.5
    )
)
SELECT coalesce(jsonb_agg(jsonb_build_object('code',code,'severity',severity,'message',message,'token_positions',token_positions)
  ORDER BY code, token_positions::text), '[]') FROM flags;
$$;
REVOKE ALL ON FUNCTION submission_check_flags(uuid) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION recheck_submission(p_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_flags jsonb; v_external jsonb;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN PERFORM require_glowly_curator(); END IF;
  PERFORM 1 FROM submissions WHERE id = p_id AND status IN ('pending','ready') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'open submission required'; END IF;
  SELECT coalesce(jsonb_agg(f ORDER BY f->>'code'), '[]') INTO v_external
    FROM submissions s CROSS JOIN LATERAL jsonb_array_elements(s.check_flags) f
    WHERE s.id = p_id AND f->>'code' IN ('web_mismatch','photo_mismatch');
  v_flags := submission_check_flags(p_id) || v_external;
  UPDATE submissions SET check_flags = v_flags, check_status = CASE WHEN v_flags = '[]' THEN 'clean' ELSE 'flagged' END,
    checked_at = now() WHERE id = p_id;
  RETURN v_flags;
END;
$$;
REVOKE ALL ON FUNCTION recheck_submission(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION recheck_submission(uuid) TO authenticated, service_role;

CREATE FUNCTION complete_submission_verification(p_id uuid, p_locked_at timestamptz, p_tokens jsonb,
  p_flags jsonb DEFAULT '[]', p_duplicate_product_id uuid DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_flags jsonb; v_ingredient uuid; t submission_tokens; v_product uuid; v_tokens jsonb;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN RAISE EXCEPTION 'service role required' USING ERRCODE = '42501'; END IF;
  IF jsonb_typeof(p_flags) IS DISTINCT FROM 'array' OR EXISTS (
    SELECT 1 FROM jsonb_array_elements(p_flags) f WHERE coalesce(f->>'code','') NOT IN ('web_mismatch','photo_mismatch')
      OR f->>'severity' IS DISTINCT FROM 'high' OR jsonb_typeof(f->'token_positions') IS DISTINCT FROM 'array'
      OR jsonb_typeof(f->'message') IS DISTINCT FROM 'string'
  ) THEN RAISE EXCEPTION 'invalid external flags'; END IF;
  PERFORM finish_submission_job(p_id, p_locked_at, p_tokens, p_duplicate_product_id);
  UPDATE submission_tokens SET ingredient_id = CASE WHEN suggestion_source IN ('exact','alias') THEN suggested_ingredient_id END,
    resolution = CASE WHEN suggestion_source IN ('exact','alias') AND suggested_ingredient_id IS NOT NULL THEN 'matched' ELSE 'new' END
    WHERE submission_id = p_id;
  SELECT submission_check_flags(p_id) || coalesce(jsonb_agg(f ORDER BY f->>'code'), '[]') INTO v_flags
    FROM jsonb_array_elements(p_flags) f;
  UPDATE submissions SET check_flags = v_flags, check_status = CASE WHEN v_flags = '[]' THEN 'clean' ELSE 'flagged' END,
    checked_at = now() WHERE id = p_id;
  IF v_flags <> '[]' OR EXISTS (SELECT 1 FROM submission_tokens WHERE submission_id = p_id
    AND ingredient_id IS NULL AND evidence->'cosing_record' IS NULL) THEN RETURN NULL; END IF;
  LOCK TABLE ingredients IN SHARE ROW EXCLUSIVE MODE;
  FOR t IN SELECT * FROM submission_tokens WHERE submission_id = p_id AND ingredient_id IS NULL ORDER BY position LOOP
    SELECT id INTO v_ingredient FROM ingredients WHERE merged_into_id IS NULL
      AND (cosing_ref_no = t.evidence->'cosing_record'->>'substanceId'
        OR inci_normalize(inci_name) = inci_normalize(t.evidence->'cosing_record'->>'inciName')) ORDER BY id LIMIT 1;
    IF v_ingredient IS NULL THEN
      INSERT INTO ingredients(inci_name, origin_submission_id) VALUES (t.evidence->'cosing_record'->>'inciName', p_id) RETURNING id INTO v_ingredient;
    END IF;
    PERFORM apply_cosing_verification(v_ingredient, t.evidence->'cosing_record');
    UPDATE submission_tokens SET ingredient_id = v_ingredient, resolution = 'matched' WHERE id = t.id;
  END LOOP;
  SELECT jsonb_agg(jsonb_build_object('position',position,'resolution','matched','ingredient_id',ingredient_id) ORDER BY position)
    INTO v_tokens FROM submission_tokens WHERE submission_id = p_id;
  v_product := apply_submission_approval(NULL, p_id, v_tokens);
  INSERT INTO audit_log(entity_type, entity_id, action, "after")
    VALUES ('submission', p_id, 'auto_approved', jsonb_build_object('product_id',v_product));
  RETURN v_product;
END;
$$;
REVOKE ALL ON FUNCTION complete_submission_verification(uuid,timestamptz,jsonb,jsonb,uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION complete_submission_verification(uuid,timestamptz,jsonb,jsonb,uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.save_submission_draft(p_id uuid, p_client_id uuid, p_revision bigint, p_draft jsonb, p_approve boolean DEFAULT false) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_actor uuid := require_glowly_curator();
  s submissions;
  r submission_draft_revisions;
  v_token jsonb;
  v_ids uuid[];
  v_offset int;
  v_before jsonb;
  v_product uuid;
BEGIN
  SELECT * INTO STRICT s FROM submissions WHERE id = p_id FOR UPDATE;
  SELECT * INTO r FROM submission_draft_revisions WHERE submission_id = p_id AND client_id = p_client_id;
  IF r.revision > p_revision THEN
    IF p_approve THEN RAISE EXCEPTION 'draft revision is stale'; END IF;
    RETURN r.product_id;
  END IF;
  IF r.revision = p_revision AND (NOT p_approve OR r.approved) THEN RETURN r.product_id; END IF;
  IF s.status NOT IN ('ready', 'pending') THEN RAISE EXCEPTION 'ready or pending submission required'; END IF;
  IF p_client_id IS NULL OR p_revision IS NULL OR p_revision < 0 OR p_approve IS NULL
    OR jsonb_typeof(p_draft) IS DISTINCT FROM 'object'
    OR jsonb_typeof(p_draft->'tokens') IS DISTINCT FROM 'array'
    OR jsonb_typeof(p_draft->'productName') IS DISTINCT FROM 'string'
    OR jsonb_typeof(p_draft->'barcode') IS DISTINCT FROM 'string'
    OR NOT (p_draft ? 'brand') THEN RAISE EXCEPTION 'invalid draft'; END IF;
  IF jsonb_array_length(p_draft->'tokens') > 500 THEN RAISE EXCEPTION 'too many ingredient rows'; END IF;
  IF p_draft->'brand' <> 'null'::jsonb THEN
    IF jsonb_typeof(p_draft->'brand') <> 'object'
      OR NOT ((p_draft->'brand' ? 'id') <> (p_draft->'brand' ? 'name')) THEN RAISE EXCEPTION 'invalid brand choice'; END IF;
    IF p_draft->'brand' ? 'id' THEN
      PERFORM 1 FROM brands WHERE id = (p_draft->'brand'->>'id')::uuid;
      IF NOT FOUND THEN RAISE EXCEPTION 'brand not found'; END IF;
    ELSIF jsonb_typeof(p_draft->'brand'->'name') IS DISTINCT FROM 'string' THEN RAISE EXCEPTION 'brand name required'; END IF;
  END IF;
  SELECT coalesce(array_agg((x->>'id')::uuid), '{}'::uuid[]) INTO v_ids FROM jsonb_array_elements(p_draft->'tokens') x;
  IF cardinality(v_ids) <> (SELECT count(DISTINCT x) FROM unnest(v_ids) x)
    OR array_position(v_ids, NULL) IS NOT NULL
    OR EXISTS (SELECT 1 FROM submission_tokens WHERE id = ANY(v_ids) AND submission_id <> p_id) THEN
    RAISE EXCEPTION 'invalid token ids';
  END IF;
  FOR v_token IN SELECT value FROM jsonb_array_elements(p_draft->'tokens') LOOP
    IF jsonb_typeof(v_token->'raw_text') IS DISTINCT FROM 'string' OR coalesce(btrim(inci_normalize(v_token->>'raw_text')), '') = ''
      OR v_token->>'resolution' IS NULL OR v_token->>'resolution' NOT IN ('pending','matched','new','junk')
      OR jsonb_typeof(v_token->'is_optional') IS DISTINCT FROM 'boolean'
      OR NOT (v_token ? 'ingredient_id') OR (v_token->>'resolution' <> 'matched' AND v_token->>'ingredient_id' IS NOT NULL) THEN
      RAISE EXCEPTION 'invalid ingredient row';
    END IF;
    IF v_token->>'ingredient_id' IS NOT NULL THEN PERFORM glowly_active_ingredient((v_token->>'ingredient_id')::uuid); END IF;
  END LOOP;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_draft->'tokens') WITH ORDINALITY x(item, n)
    WHERE (item->>'position')::int IS DISTINCT FROM n - 1) THEN RAISE EXCEPTION 'contiguous token positions required'; END IF;
  IF r.revision IS DISTINCT FROM p_revision THEN
    SELECT jsonb_build_object('identity', curator_draft, 'tokens',
      (SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY position), '[]') FROM submission_tokens t WHERE submission_id = p_id))
      INTO v_before FROM submissions WHERE id = p_id;
    SELECT coalesce(max(position), -1) + 1 + jsonb_array_length(p_draft->'tokens') INTO v_offset FROM submission_tokens WHERE submission_id = p_id;
    UPDATE submission_tokens SET position = position + v_offset WHERE submission_id = p_id;
    DELETE FROM submission_tokens WHERE submission_id = p_id AND NOT (id = ANY(v_ids));
    FOR v_token IN SELECT value FROM jsonb_array_elements(p_draft->'tokens') LOOP
      INSERT INTO submission_tokens(id, submission_id, position, raw_text, normalized, ingredient_id, resolution, evidence)
        VALUES ((v_token->>'id')::uuid, p_id, (v_token->>'position')::int, btrim(v_token->>'raw_text'), inci_normalize(v_token->>'raw_text'),
          (v_token->>'ingredient_id')::uuid, v_token->>'resolution', jsonb_build_object('is_optional', v_token->'is_optional'))
        ON CONFLICT (id) DO UPDATE SET position = EXCLUDED.position, raw_text = EXCLUDED.raw_text,
          normalized = EXCLUDED.normalized, ingredient_id = EXCLUDED.ingredient_id, resolution = EXCLUDED.resolution,
          suggested_ingredient_id = CASE WHEN submission_tokens.raw_text = EXCLUDED.raw_text THEN submission_tokens.suggested_ingredient_id END,
          suggestion_source = CASE WHEN submission_tokens.raw_text = EXCLUDED.raw_text THEN submission_tokens.suggestion_source END,
          confidence = CASE WHEN submission_tokens.raw_text = EXCLUDED.raw_text THEN submission_tokens.confidence END,
          evidence = (CASE WHEN submission_tokens.raw_text = EXCLUDED.raw_text THEN coalesce(submission_tokens.evidence, '{}'::jsonb)
            ELSE coalesce(submission_tokens.evidence, '{}'::jsonb) - 'cosing_record' - 'cosing' - 'catalog_match_source' END) || EXCLUDED.evidence
          WHERE submission_tokens.submission_id = p_id;
      IF NOT FOUND THEN RAISE EXCEPTION 'invalid token ids'; END IF;
    END LOOP;
    UPDATE submissions SET curator_draft = p_draft - 'tokens' WHERE id = p_id;
    INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor)
      VALUES ('submission', p_id, 'save_draft', v_before, p_draft, v_actor);
  END IF;
  PERFORM recheck_submission(p_id);
  IF p_approve THEN
    v_product := approve_submission(p_id, p_draft->'tokens', (p_draft->'brand'->>'id')::uuid,
      p_brand_name => p_draft->'brand'->>'name', p_product_name => p_draft->>'productName', p_barcode => p_draft->>'barcode');
  END IF;
  INSERT INTO submission_draft_revisions(submission_id, client_id, revision, approved, product_id)
    VALUES (p_id, p_client_id, p_revision, p_approve, v_product)
    ON CONFLICT (submission_id, client_id) DO UPDATE SET revision = EXCLUDED.revision, approved = EXCLUDED.approved, product_id = EXCLUDED.product_id;
  RETURN v_product;
END;
$$;
REVOKE ALL ON FUNCTION public.save_submission_draft(uuid,uuid,bigint,jsonb,boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.save_submission_draft(uuid,uuid,bigint,jsonb,boolean) TO authenticated;
