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
    WHERE i.ingredient_id = p_ingredient_id AND cardinality(i.functions) > 0
      AND cardinality(w.quick_facts) > 0 AND nullif(trim(w.summary), '') IS NOT NULL
      AND nullif(trim(w.details), '') IS NOT NULL) THEN
    RAISE EXCEPTION 'Cannot publish: functions, quick facts, summary, and details are required';
  END IF;
  UPDATE ingredient_writeups SET editorial_metadata = editorial_metadata || '{"status":"published"}'::jsonb
    WHERE ingredient_id = p_ingredient_id;
  UPDATE ingredient_enrichment_queue SET status = 'ingredient_description_filled', review_reason = NULL,
    claim_id = NULL, locked_at = NULL, anthropic_batch_id = NULL WHERE ingredient_id = p_ingredient_id;
END;
$$;

REVOKE ALL ON FUNCTION public.publish_ingredient_enrichment_review(UUID, public.ingredient_rating, TEXT[], TEXT[], TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.publish_ingredient_enrichment_review(UUID, public.ingredient_rating, TEXT[], TEXT[], TEXT, TEXT) TO service_role, authenticated;
