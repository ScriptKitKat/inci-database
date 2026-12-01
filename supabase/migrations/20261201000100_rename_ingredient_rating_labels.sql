DO $$
DECLARE
  v_labels TEXT[];
BEGIN
  SELECT array_agg(enumlabel::TEXT ORDER BY enumsortorder) INTO v_labels
  FROM pg_catalog.pg_enum
  WHERE enumtypid = 'public.ingredient_rating'::regtype;
  IF v_labels = ARRAY['ew_ew','okie','yippe','wowza'] THEN
    ALTER TYPE public.ingredient_rating RENAME VALUE 'okie' TO 'neutral';
    ALTER TYPE public.ingredient_rating RENAME VALUE 'yippe' TO 'goodie';
  ELSIF v_labels IS DISTINCT FROM ARRAY['ew_ew','neutral','goodie','wowza'] THEN
    RAISE EXCEPTION 'Unexpected ingredient_rating labels: %', v_labels;
  END IF;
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
      OR p_payload->>'rating' NOT IN ('ew_ew','neutral','goodie','wowza')))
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

REVOKE ALL ON FUNCTION public.apply_ingredient_enrichment(UUID, UUID, JSONB, REAL, INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.apply_ingredient_enrichment(UUID, UUID, JSONB, REAL, INTEGER) TO service_role, authenticated;

NOTIFY pgrst, 'reload schema';
