ALTER TABLE public.ingredient_enrichment_queue ADD COLUMN IF NOT EXISTS proposal JSONB;
DO $$
DECLARE
  v_constraint RECORD;
  v_columns TEXT;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_constraint
    WHERE conrelid = 'public.ingredient_enrichment_queue'::regclass
      AND conname = 'ingredient_enrichment_queue_proposal_check') THEN
    ALTER TABLE public.ingredient_enrichment_queue ADD CONSTRAINT ingredient_enrichment_queue_proposal_check
      CHECK (proposal IS NULL OR jsonb_typeof(proposal) = 'object');
  END IF;
  FOR v_constraint IN
    SELECT DISTINCT c.conname FROM pg_catalog.pg_constraint c
    JOIN pg_catalog.pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = ANY(c.conkey)
    WHERE c.conrelid = 'public.ingredient_enrichment_queue'::regclass
      AND c.contype = 'c' AND a.attname = 'status'
  LOOP
    EXECUTE format('ALTER TABLE public.ingredient_enrichment_queue DROP CONSTRAINT %I', v_constraint.conname);
  END LOOP;
  ALTER TABLE public.ingredient_enrichment_queue ADD CONSTRAINT ingredient_enrichment_queue_status_check
    CHECK (status IN ('unfilled','ingredient_information_filled','ingredient_description_filled','pending_human','skipped'));
  REVOKE SELECT ON public.ingredient_enrichment_queue FROM PUBLIC, anon, authenticated;
  REVOKE SELECT (proposal) ON public.ingredient_enrichment_queue FROM PUBLIC, anon, authenticated;
  SELECT string_agg(quote_ident(attname), ', ' ORDER BY attnum) INTO v_columns
    FROM pg_catalog.pg_attribute WHERE attrelid = 'public.ingredient_enrichment_queue'::regclass
      AND attnum > 0 AND NOT attisdropped AND attname <> 'proposal';
  EXECUTE format('GRANT SELECT (%s) ON public.ingredient_enrichment_queue TO anon, authenticated', v_columns);
END;
$$;

GRANT SELECT ON public.ingredient_enrichment_queue, public.ingredient_information, public.ingredient_writeups TO service_role;

CREATE OR REPLACE FUNCTION public.ingredient_function_catalog()
RETURNS TEXT[] LANGUAGE sql IMMUTABLE PARALLEL SAFE
AS $$ SELECT ARRAY[
    'humectant',
    'emollient',
    'occlusive',
    'skin_conditioning',
    'barrier_supporting',
    'soothing',
    'antioxidant',
    'exfoliating',
    'keratolytic',
    'anti_acne',
    'sebum_regulating',
    'antimicrobial',
    'skin_brightening',
    'pigmentation_regulating',
    'skin_renewal',
    'firming',
    'smoothing',
    'skin_protecting',
    'uv_filtering',
    'astringent',
    'absorbent_mattifying',
    'cooling',
    'warming',
    'deodorizing',
    'self_tanning',
    'solvent',
    'surfactant_cleansing',
    'emulsifier',
    'emulsion_stabilizer',
    'viscosity_controlling',
    'gelling',
    'film_forming',
    'preservative',
    'preservative_booster',
    'chelating',
    'ph_adjusting_buffering',
    'fragrance_perfuming',
    'colorant_opacifying',
    'abrasive',
    'anticaking',
    'anticorrosive',
    'antidandruff',
    'antifoaming',
    'antiplaque',
    'antiperspirant',
    'antistatic',
    'binding',
    'bleaching',
    'bulking',
    'denaturant',
    'depilatory',
    'detangling',
    'flavoring',
    'foam_boosting',
    'foaming',
    'hair_conditioning',
    'hair_dyeing',
    'hair_fixing',
    'hair_waving_or_straightening',
    'hydrotrope',
    'masking',
    'nail_conditioning',
    'oral_care',
    'oxidizing',
    'plasticizer',
    'propellant',
    'reducing',
    'refatting',
    'refreshing',
    'stabilizing',
    'surfactant',
    'tanning',
    'tonic',
    'uv_absorber'
  ]::TEXT[]; $$;

CREATE OR REPLACE FUNCTION public.ingredient_functions_are_valid(function_values TEXT[])
RETURNS BOOLEAN LANGUAGE sql IMMUTABLE PARALLEL SAFE
AS $$ SELECT COALESCE(bool_and(value = ANY(public.ingredient_function_catalog())), true)
  FROM unnest(function_values) AS value; $$;

DROP FUNCTION IF EXISTS public.review_ingredient_enrichment(UUID, UUID, TEXT);
CREATE OR REPLACE FUNCTION public.review_ingredient_enrichment(
  p_ingredient_id UUID, p_claim_id UUID, p_reason TEXT, p_proposal JSONB DEFAULT NULL
) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM assert_curator_or_service();
  UPDATE ingredient_enrichment_queue
  SET proposal = CASE WHEN jsonb_typeof(p_proposal) = 'object' THEN p_proposal ELSE NULL END,
      status = 'pending_human', review_reason = left(p_reason, 500),
      claim_id = NULL, locked_at = NULL, anthropic_batch_id = NULL
  WHERE ingredient_id = p_ingredient_id AND claim_id = p_claim_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.apply_ingredient_enrichment(
  p_ingredient_id UUID, p_claim_id UUID, p_payload JSONB,
  p_threshold REAL DEFAULT 0.8, p_max_attempts INTEGER DEFAULT 3
) RETURNS TEXT
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  q ingredient_enrichment_queue%ROWTYPE;
  v_functions TEXT[];
  v_facts TEXT[];
  v_information BOOLEAN;
  v_description BOOLEAN;
  v_status TEXT;
BEGIN
  PERFORM assert_curator_or_service();
  SELECT * INTO q FROM ingredient_enrichment_queue WHERE ingredient_id = p_ingredient_id FOR UPDATE;
  IF q.ingredient_id IS NULL THEN RAISE EXCEPTION 'enrichment queue row missing'; END IF;
  IF q.claim_id IS NULL THEN RETURN q.status; END IF;
  IF q.claim_id IS DISTINCT FROM p_claim_id THEN RAISE EXCEPTION 'stale enrichment claim'; END IF;
  IF p_threshold IS NULL OR p_threshold < 0 OR p_threshold > 1 THEN
    RAISE EXCEPTION 'invalid enrichment threshold';
  END IF;
  IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object'
    OR NOT p_payload ?& ARRAY['rating','functions','quick_facts','summary','details','confidence','rationale']
    OR p_payload - ARRAY['rating','functions','quick_facts','summary','details','confidence','rationale'] <> '{}'
    OR jsonb_typeof(p_payload->'confidence') IS DISTINCT FROM 'number'
    OR (p_payload->>'confidence')::numeric NOT BETWEEN 0 AND 1
    OR jsonb_typeof(p_payload->'rationale') IS DISTINCT FROM 'string'
    OR length(trim(p_payload->>'rationale')) NOT BETWEEN 1 AND 500
    OR (p_payload->'rating' <> 'null' AND (jsonb_typeof(p_payload->'rating') <> 'string'
      OR p_payload->>'rating' NOT IN ('ew_ew','okie','yippe','wowza')))
    OR (p_payload->'functions' <> 'null' AND jsonb_typeof(p_payload->'functions') <> 'array')
    OR (p_payload->'quick_facts' <> 'null' AND jsonb_typeof(p_payload->'quick_facts') <> 'array')
    OR (p_payload->'summary' <> 'null' AND (jsonb_typeof(p_payload->'summary') <> 'string'
      OR length(trim(p_payload->>'summary')) NOT BETWEEN 1 AND 2000))
    OR (p_payload->'details' <> 'null' AND (jsonb_typeof(p_payload->'details') <> 'string'
      OR length(trim(p_payload->>'details')) NOT BETWEEN 1 AND 10000)) THEN
    PERFORM review_ingredient_enrichment(p_ingredient_id, p_claim_id, 'invalid_enrichment_result', p_payload);
    RETURN 'pending_human';
  END IF;
  IF (p_payload->>'confidence')::numeric < p_threshold THEN
    PERFORM review_ingredient_enrichment(p_ingredient_id, p_claim_id, 'enrichment_confidence_below_threshold', p_payload);
    RETURN 'pending_human';
  END IF;
  SELECT coalesce(array_agg(value #>> '{}'), '{}') INTO v_functions
    FROM jsonb_array_elements(nullif(p_payload->'functions', 'null'));
  SELECT coalesce(array_agg(value #>> '{}'), '{}') INTO v_facts
    FROM jsonb_array_elements(nullif(p_payload->'quick_facts', 'null'));
  IF cardinality(v_functions) > 100 OR cardinality(v_facts) > 10
    OR EXISTS (SELECT 1 FROM jsonb_array_elements(
      coalesce(nullif(p_payload->'functions','null'), '[]') ||
      coalesce(nullif(p_payload->'quick_facts','null'), '[]')) x
      WHERE jsonb_typeof(x) <> 'string' OR length(trim(x #>> '{}')) NOT BETWEEN 1 AND 500)
    OR cardinality(v_functions) <> (SELECT count(DISTINCT x) FROM unnest(v_functions) x)
    OR cardinality(v_facts) <> (SELECT count(DISTINCT x) FROM unnest(v_facts) x)
    OR NOT ingredient_functions_are_valid(v_functions) THEN
    PERFORM review_ingredient_enrichment(p_ingredient_id, p_claim_id, 'invalid_enrichment_result', p_payload);
    RETURN 'pending_human';
  END IF;
  INSERT INTO ingredient_information (ingredient_id) VALUES (p_ingredient_id) ON CONFLICT DO NOTHING;
  INSERT INTO ingredient_writeups (ingredient_id, editorial_metadata)
    VALUES (p_ingredient_id, '{"status":"draft"}') ON CONFLICT DO NOTHING;
  UPDATE ingredient_information
  SET rating = coalesce(rating, (p_payload->>'rating')::ingredient_rating),
    functions = CASE WHEN cardinality(functions) = 0 THEN v_functions ELSE functions END
  WHERE ingredient_id = p_ingredient_id AND (
    (rating IS NULL AND p_payload->>'rating' IS NOT NULL)
    OR (cardinality(functions) = 0 AND cardinality(v_functions) > 0));
  UPDATE ingredient_writeups
  SET quick_facts = CASE WHEN cardinality(quick_facts) = 0 THEN v_facts ELSE quick_facts END,
    summary = CASE WHEN nullif(trim(summary), '') IS NULL THEN p_payload->>'summary' ELSE summary END,
    details = CASE WHEN nullif(trim(details), '') IS NULL THEN p_payload->>'details' ELSE details END,
    editorial_metadata = CASE WHEN nullif(editorial_metadata->>'status', '') IS NULL
      THEN editorial_metadata || '{"status":"draft"}'::jsonb ELSE editorial_metadata END
  WHERE ingredient_id = p_ingredient_id AND (
    (cardinality(quick_facts) = 0 AND cardinality(v_facts) > 0)
    OR (nullif(trim(summary), '') IS NULL AND p_payload->>'summary' IS NOT NULL)
    OR (nullif(trim(details), '') IS NULL AND p_payload->>'details' IS NOT NULL));
  SELECT rating IS NOT NULL AND cardinality(functions) > 0 INTO v_information
    FROM ingredient_information WHERE ingredient_id = p_ingredient_id;
  SELECT cardinality(quick_facts) > 0 AND nullif(trim(summary), '') IS NOT NULL
    AND nullif(trim(details), '') IS NOT NULL INTO v_description
    FROM ingredient_writeups WHERE ingredient_id = p_ingredient_id;
  v_status := CASE WHEN v_information THEN 'ingredient_information_filled' ELSE 'unfilled' END;
  UPDATE ingredient_enrichment_queue SET status = v_status WHERE ingredient_id = p_ingredient_id;
  IF v_information AND v_description THEN v_status := 'ingredient_description_filled'; END IF;
  UPDATE ingredient_enrichment_queue SET status = v_status, anthropic_batch_id = NULL,
    claim_id = NULL, locked_at = NULL, review_reason = NULL
  WHERE ingredient_id = p_ingredient_id;
  IF v_status <> 'ingredient_description_filled' THEN
    UPDATE ingredient_enrichment_queue SET claim_id = p_claim_id WHERE ingredient_id = p_ingredient_id;
    PERFORM fail_ingredient_enrichment(p_ingredient_id, p_claim_id, 'incomplete_enrichment', p_max_attempts);
  END IF;
  RETURN (SELECT status FROM ingredient_enrichment_queue WHERE ingredient_id = p_ingredient_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.ingredient_enrichment_context(p_ingredient_id UUID)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM assert_curator_or_service();
  RETURN (
    SELECT jsonb_build_object(
      'inci_name', i.inci_name,
      'aliases', COALESCE((SELECT jsonb_agg(a.alias ORDER BY a.alias)
        FROM ingredient_aliases a WHERE a.ingredient_id = i.id), '[]'::jsonb),
      'information', (SELECT to_jsonb(x) - 'id' - 'ingredient_id' - 'created_at' - 'updated_at'
        FROM ingredient_information x WHERE x.ingredient_id = i.id),
      'writeup', (SELECT to_jsonb(w) - 'id' - 'ingredient_id' - 'created_at' - 'updated_at'
        FROM ingredient_writeups w WHERE w.ingredient_id = i.id),
      'allowed_functions', to_jsonb(ingredient_function_catalog())
    ) FROM ingredients i WHERE i.id = p_ingredient_id
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.publish_ingredient_enrichment_review(
  p_ingredient_id UUID, p_rating public.ingredient_rating DEFAULT NULL,
  p_functions TEXT[] DEFAULT NULL, p_quick_facts TEXT[] DEFAULT NULL,
  p_summary TEXT DEFAULT NULL, p_details TEXT DEFAULT NULL
) RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  PERFORM assert_curator_or_service();
  PERFORM 1 FROM ingredient_enrichment_queue
    WHERE ingredient_id = p_ingredient_id AND status = 'pending_human' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ingredient is not pending human review'; END IF;
  IF NOT ingredient_functions_are_valid(p_functions)
    OR cardinality(p_functions) <> (SELECT count(DISTINCT f) FROM unnest(p_functions) f)
    OR EXISTS (SELECT 1 FROM unnest(p_functions) f WHERE f IS NULL OR trim(f) = '')
    OR cardinality(p_quick_facts) > 10
    OR cardinality(p_quick_facts) <> (SELECT count(DISTINCT trim(f)) FROM unnest(p_quick_facts) f)
    OR EXISTS (SELECT 1 FROM unnest(p_quick_facts) f WHERE f IS NULL OR length(trim(f)) NOT BETWEEN 1 AND 500)
    OR length(trim(p_summary)) > 2000 OR length(trim(p_details)) > 10000 THEN
    RAISE EXCEPTION 'invalid ingredient review fields';
  END IF;
  INSERT INTO ingredient_information (ingredient_id) VALUES (p_ingredient_id) ON CONFLICT DO NOTHING;
  INSERT INTO ingredient_writeups (ingredient_id) VALUES (p_ingredient_id) ON CONFLICT DO NOTHING;
  UPDATE ingredient_information SET rating = coalesce(p_rating, rating),
    functions = CASE WHEN cardinality(p_functions) > 0 THEN p_functions ELSE functions END
    WHERE ingredient_id = p_ingredient_id;
  UPDATE ingredient_writeups SET
    quick_facts = CASE WHEN cardinality(p_quick_facts) > 0
      THEN ARRAY(SELECT trim(f) FROM unnest(p_quick_facts) f) ELSE quick_facts END,
    summary = coalesce(nullif(trim(p_summary), ''), summary),
    details = coalesce(nullif(trim(p_details), ''), details)
    WHERE ingredient_id = p_ingredient_id;
  IF NOT EXISTS (SELECT 1 FROM ingredient_information i JOIN ingredient_writeups w USING (ingredient_id)
    WHERE i.ingredient_id = p_ingredient_id AND i.rating IS NOT NULL AND cardinality(i.functions) > 0
      AND cardinality(w.quick_facts) > 0 AND nullif(trim(w.summary), '') IS NOT NULL
      AND nullif(trim(w.details), '') IS NOT NULL) THEN
    RAISE EXCEPTION 'Cannot publish: rating, functions, quick facts, summary, and details are required';
  END IF;
  UPDATE ingredient_writeups SET editorial_metadata = editorial_metadata || '{"status":"published"}'::jsonb
    WHERE ingredient_id = p_ingredient_id;
  UPDATE ingredient_enrichment_queue SET status = 'ingredient_description_filled', review_reason = NULL,
    claim_id = NULL, locked_at = NULL, anthropic_batch_id = NULL WHERE ingredient_id = p_ingredient_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.retry_ingredient_enrichment(p_ingredient_id UUID)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  PERFORM assert_curator_or_service();
  UPDATE ingredient_enrichment_queue SET status = 'unfilled', review_reason = NULL,
    claim_id = NULL, locked_at = NULL, anthropic_batch_id = NULL, proposal = NULL
    WHERE ingredient_id = p_ingredient_id AND status = 'pending_human';
  IF NOT FOUND THEN RAISE EXCEPTION 'ingredient is not pending human review'; END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.skip_ingredient_enrichment(p_ingredient_id UUID)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  PERFORM assert_curator_or_service();
  UPDATE ingredient_enrichment_queue SET status = 'skipped', review_reason = NULL,
    claim_id = NULL, locked_at = NULL, anthropic_batch_id = NULL, proposal = NULL
    WHERE ingredient_id = p_ingredient_id AND status = 'pending_human';
  IF NOT FOUND THEN RAISE EXCEPTION 'ingredient is not pending human review'; END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.review_ingredient_enrichment(UUID, UUID, TEXT, JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_ingredient_enrichment(UUID, UUID, TEXT, JSONB) TO service_role, authenticated;
REVOKE ALL ON FUNCTION public.publish_ingredient_enrichment_review(UUID, public.ingredient_rating, TEXT[], TEXT[], TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.publish_ingredient_enrichment_review(UUID, public.ingredient_rating, TEXT[], TEXT[], TEXT, TEXT) TO service_role, authenticated;
REVOKE ALL ON FUNCTION public.retry_ingredient_enrichment(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.retry_ingredient_enrichment(UUID) TO service_role, authenticated;
REVOKE ALL ON FUNCTION public.skip_ingredient_enrichment(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.skip_ingredient_enrichment(UUID) TO service_role, authenticated;
