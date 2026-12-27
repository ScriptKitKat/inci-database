CREATE FUNCTION public.reorder_submission_tokens(p_submission_id uuid, p_token_ids uuid[]) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_count int; v_offset int; v_before jsonb;
BEGIN
  PERFORM 1 FROM submissions WHERE id = p_submission_id AND status IN ('ready','pending') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ready or pending submission required'; END IF;
  SELECT count(*) INTO v_count FROM submission_tokens WHERE submission_id = p_submission_id;
  IF p_token_ids IS NULL OR array_position(p_token_ids, NULL) IS NOT NULL
    OR cardinality(p_token_ids) <> v_count
    OR (SELECT count(DISTINCT x) FROM unnest(p_token_ids) x) <> v_count
    OR EXISTS (SELECT 1 FROM unnest(p_token_ids) x WHERE NOT EXISTS (SELECT 1 FROM submission_tokens WHERE submission_id = p_submission_id AND id = x)) THEN
    RAISE EXCEPTION 'reorder every token exactly once';
  END IF;
  SELECT jsonb_agg(jsonb_build_object('id', id, 'position', position) ORDER BY position) INTO v_before FROM submission_tokens WHERE submission_id = p_submission_id;
  SELECT coalesce(max(position), -1) + 1 INTO v_offset FROM submission_tokens WHERE submission_id = p_submission_id;
  UPDATE submission_tokens SET position = position + v_offset WHERE submission_id = p_submission_id;
  UPDATE submission_tokens t SET position = o.ordinality - 1
    FROM unnest(p_token_ids) WITH ORDINALITY AS o(id, ordinality)
    WHERE t.submission_id = p_submission_id AND t.id = o.id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor)
    VALUES ('submission', p_submission_id, 'reorder_tokens', v_before,
      (SELECT jsonb_agg(jsonb_build_object('id', id, 'position', position) ORDER BY position) FROM submission_tokens WHERE submission_id = p_submission_id), v_actor);
END;
$$;

REVOKE ALL ON FUNCTION public.reorder_submission_tokens(uuid,uuid[]) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.reorder_submission_tokens(uuid,uuid[]) TO authenticated;
