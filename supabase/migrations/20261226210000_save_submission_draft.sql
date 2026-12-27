ALTER TABLE public.submissions ADD COLUMN curator_draft jsonb;

CREATE TABLE public.submission_draft_revisions (
  submission_id uuid NOT NULL REFERENCES public.submissions(id) ON DELETE CASCADE,
  client_id uuid NOT NULL,
  revision bigint NOT NULL CHECK (revision >= 0),
  approved boolean NOT NULL DEFAULT false,
  product_id uuid,
  PRIMARY KEY (submission_id, client_id)
);
ALTER TABLE public.submission_draft_revisions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.submission_draft_revisions FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.save_submission_draft(p_id uuid, p_client_id uuid, p_revision bigint, p_draft jsonb, p_approve boolean DEFAULT false) RETURNS uuid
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
          suggested_ingredient_id = NULL,
          suggestion_source = NULL,
          confidence = NULL,
          evidence = coalesce(submission_tokens.evidence, '{}'::jsonb) || EXCLUDED.evidence
          WHERE submission_tokens.submission_id = p_id;
      IF NOT FOUND THEN RAISE EXCEPTION 'invalid token ids'; END IF;
    END LOOP;
    UPDATE submissions SET curator_draft = p_draft - 'tokens' WHERE id = p_id;
    INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor)
      VALUES ('submission', p_id, 'save_draft', v_before, p_draft, v_actor);
  END IF;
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
