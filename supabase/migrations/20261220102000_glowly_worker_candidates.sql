CREATE FUNCTION ingredient_verification_candidates(p_limit int DEFAULT 25)
RETURNS TABLE(ingredient_id uuid, inci_name text, usage_count bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT i.id, i.inci_name, count(pi.ingredient_id) FROM ingredients i
    LEFT JOIN product_ingredients pi ON pi.ingredient_id = i.id
    WHERE i.verified_at IS NULL AND i.merged_into_id IS NULL
      AND NOT EXISTS (SELECT 1 FROM audit_log a WHERE a.entity_type = 'cosing_lookup' AND a.action = 'checked'
        AND lower(btrim(a."after"->>'name')) = lower(btrim(i.inci_name)) AND a."after"->'result' = 'null'::jsonb)
    GROUP BY i.id ORDER BY count(pi.ingredient_id) DESC, i.created_at, i.id LIMIT least(greatest(p_limit, 1), 100);
$$;
REVOKE ALL ON FUNCTION ingredient_verification_candidates(int) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION ingredient_verification_candidates(int) TO service_role;
CREATE INDEX audit_log_cosing_name ON audit_log (lower(btrim("after"->>'name')), created_at DESC)
  WHERE entity_type = 'cosing_lookup' AND action = 'checked';
