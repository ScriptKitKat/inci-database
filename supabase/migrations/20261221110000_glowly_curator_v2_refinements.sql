ALTER TABLE public.ingredients ADD COLUMN cas_no text CHECK (cas_no IS NULL OR btrim(cas_no) <> ''), ADD COLUMN ec_no text CHECK (ec_no IS NULL OR btrim(ec_no) <> '');
ALTER TABLE public.tags DROP CONSTRAINT tags_type_check;
ALTER TABLE public.tags ADD CONSTRAINT tags_type_check CHECK (type IN ('benefit','concern','allergen','skin_type','origin','flag'));
ALTER TABLE public.ingredient_warnings ALTER COLUMN scope DROP NOT NULL;
ALTER TABLE public.ingredient_warnings DROP CONSTRAINT ingredient_warnings_kind_check;
UPDATE public.ingredient_warnings SET kind = 'sun_sensitivity' WHERE kind = 'sun';
ALTER TABLE public.ingredient_warnings ADD CONSTRAINT ingredient_warnings_kind_check CHECK (kind IN ('time_of_day','sun_sensitivity','body_area','irritation','interaction'));
ALTER TABLE public.audit_log ADD COLUMN payload jsonb NOT NULL DEFAULT '{}';
CREATE UNIQUE INDEX audit_log_single_undo ON public.audit_log ((payload->>'reverted_audit_id')) WHERE action = 'undo';


ALTER TABLE public.ingredient_profiles ALTER COLUMN source_id DROP NOT NULL;

ALTER TABLE public.ingredient_functions ALTER COLUMN source_id DROP NOT NULL;

ALTER TABLE public.ingredient_notes ALTER COLUMN source_id DROP NOT NULL;

ALTER TABLE public.ingredient_warnings ALTER COLUMN source_id DROP NOT NULL;

ALTER TABLE public.ingredient_regulations ALTER COLUMN source_id DROP NOT NULL;

CREATE OR REPLACE FUNCTION glowly_source(p_url text, p_title text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_id uuid;
BEGIN
  IF nullif(btrim(p_url), '') IS NULL THEN RETURN NULL; END IF;
  INSERT INTO sources(url, title) VALUES (btrim(p_url), nullif(btrim(p_title), ''))
    ON CONFLICT (url) DO UPDATE SET title = coalesce(excluded.title, sources.title) RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

DROP FUNCTION public.create_ingredient(text,text);

CREATE OR REPLACE FUNCTION create_ingredient(p_inci_name text, p_cosing_ref_no text DEFAULT NULL, p_cas_no text DEFAULT NULL, p_ec_no text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_id uuid;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended(lower(btrim(p_inci_name)), 0));
  IF EXISTS (SELECT 1 FROM ingredients WHERE lower(inci_name) = lower(btrim(p_inci_name))) THEN RAISE EXCEPTION 'ingredient already exists' USING ERRCODE = '23505'; END IF;
  INSERT INTO ingredients(inci_name, cosing_ref_no, cas_no, ec_no) VALUES (btrim(p_inci_name), nullif(btrim(p_cosing_ref_no), ''), nullif(btrim(p_cas_no), ''), nullif(btrim(p_ec_no), '')) RETURNING id INTO v_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', v_id, 'create', NULL, (SELECT to_jsonb(i) FROM ingredients i WHERE id = v_id), v_actor, NULL);
  RETURN v_id;
END;
$$;

DROP FUNCTION public.update_ingredient(uuid,text,text);

CREATE OR REPLACE FUNCTION update_ingredient(p_id uuid, p_inci_name text, p_cosing_ref_no text DEFAULT NULL, p_cas_no text DEFAULT NULL, p_ec_no text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb;
BEGIN
  PERFORM glowly_active_ingredient(p_id);
  PERFORM pg_advisory_xact_lock(hashtextextended(lower(btrim(p_inci_name)), 0));
  IF EXISTS (SELECT 1 FROM ingredients WHERE id <> p_id AND lower(inci_name) = lower(btrim(p_inci_name))) THEN RAISE EXCEPTION 'ingredient already exists' USING ERRCODE = '23505'; END IF;
  SELECT to_jsonb(i) INTO STRICT v_before FROM ingredients i WHERE id = p_id;
  UPDATE ingredients SET inci_name = btrim(p_inci_name), cosing_ref_no = nullif(btrim(p_cosing_ref_no), ''), cas_no = nullif(btrim(p_cas_no), ''), ec_no = nullif(btrim(p_ec_no), '') WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_id, 'update', v_before, (SELECT to_jsonb(i) FROM ingredients i WHERE id = p_id), v_actor, NULL);
END;
$$;

CREATE OR REPLACE FUNCTION upsert_ingredient_profile(p_ingredient_id uuid, p_rating text, p_summary text, p_source_url text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb; v_source uuid;
BEGIN
  PERFORM glowly_active_ingredient(p_ingredient_id);
  SELECT to_jsonb(p) INTO v_before FROM ingredient_profiles p WHERE ingredient_id = p_ingredient_id;
  v_source := glowly_source(p_source_url);
  INSERT INTO ingredient_profiles(ingredient_id, rating, summary, source_id, reviewed_by, reviewed_at)
    VALUES (p_ingredient_id, p_rating, btrim(p_summary), v_source, v_actor, now())
    ON CONFLICT (ingredient_id) DO UPDATE SET rating = excluded.rating, summary = excluded.summary, source_id = excluded.source_id, reviewed_by = excluded.reviewed_by, reviewed_at = excluded.reviewed_at;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_ingredient_id, 'upsert_profile', v_before, (SELECT to_jsonb(p) FROM ingredient_profiles p WHERE ingredient_id = p_ingredient_id), v_actor, NULL);
END;
$$;

CREATE OR REPLACE FUNCTION set_ingredient_functions(p_ingredient_id uuid, p_function_ids uuid[], p_source_url text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb; v_source uuid;
BEGIN
  PERFORM glowly_active_ingredient(p_ingredient_id);
  IF p_function_ids IS NULL OR EXISTS (SELECT 1 FROM unnest(p_function_ids) requested(id) WHERE requested.id IS NULL OR NOT EXISTS (SELECT 1 FROM functions t WHERE t.id = requested.id)) THEN RAISE EXCEPTION 'controlled functions required'; END IF;
  SELECT jsonb_agg(to_jsonb(a)) INTO v_before FROM ingredient_functions a WHERE ingredient_id = p_ingredient_id;
  v_source := glowly_source(p_source_url);
  DELETE FROM ingredient_functions WHERE ingredient_id = p_ingredient_id;
  INSERT INTO ingredient_functions(ingredient_id, function_id, source_id) SELECT p_ingredient_id, id, v_source FROM (SELECT DISTINCT unnest(p_function_ids) AS id) t;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_ingredient_id, 'set_functions', v_before, (SELECT jsonb_agg(to_jsonb(a)) FROM ingredient_functions a WHERE ingredient_id = p_ingredient_id), v_actor, NULL);
END;
$$;

CREATE OR REPLACE FUNCTION set_ingredient_tags(p_ingredient_id uuid, p_tag_ids uuid[], p_source_url text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb; v_source uuid;
BEGIN
  PERFORM glowly_active_ingredient(p_ingredient_id);
  IF p_tag_ids IS NULL OR EXISTS (SELECT 1 FROM unnest(p_tag_ids) requested(id) WHERE requested.id IS NULL OR NOT EXISTS (SELECT 1 FROM tags t WHERE t.id = requested.id)) THEN RAISE EXCEPTION 'controlled tags required'; END IF;
  SELECT jsonb_agg(to_jsonb(a)) INTO v_before FROM ingredient_tags a WHERE ingredient_id = p_ingredient_id;
  v_source := glowly_source(p_source_url);
  DELETE FROM ingredient_tags WHERE ingredient_id = p_ingredient_id;
  INSERT INTO ingredient_tags(ingredient_id, tag_id, source_id) SELECT p_ingredient_id, id, v_source FROM (SELECT DISTINCT unnest(p_tag_ids) AS id) t;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_ingredient_id, 'set_tags', v_before, (SELECT jsonb_agg(to_jsonb(a)) FROM ingredient_tags a WHERE ingredient_id = p_ingredient_id), v_actor, NULL);
END;
$$;

CREATE OR REPLACE FUNCTION upsert_ingredient_note(p_id uuid, p_ingredient_id uuid, p_kind text, p_body text, p_sort_order int, p_source_url text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb; v_source uuid; v_id uuid;
BEGIN
  PERFORM glowly_active_ingredient(p_ingredient_id);
  IF p_id IS NOT NULL THEN
    SELECT to_jsonb(r) INTO STRICT v_before FROM ingredient_notes r WHERE id = p_id AND ingredient_id = p_ingredient_id FOR UPDATE;
  END IF;
  v_source := glowly_source(p_source_url);
  INSERT INTO ingredient_notes(id, ingredient_id, kind, body, sort_order, source_id) VALUES (coalesce(p_id, gen_random_uuid()), p_ingredient_id, p_kind, p_body, p_sort_order, v_source)
    ON CONFLICT (id) DO UPDATE SET kind = excluded.kind, body = excluded.body, sort_order = excluded.sort_order, source_id = excluded.source_id RETURNING id INTO v_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_ingredient_id, 'upsert_note', v_before, (SELECT to_jsonb(r) FROM ingredient_notes r WHERE id = v_id), v_actor, NULL);
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION upsert_ingredient_warning(p_id uuid, p_ingredient_id uuid, p_kind text, p_scope text DEFAULT NULL, p_severity text DEFAULT 'info', p_message text DEFAULT NULL, p_source_url text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb; v_source uuid; v_id uuid;
BEGIN
  PERFORM glowly_active_ingredient(p_ingredient_id);
  IF p_id IS NOT NULL THEN
    SELECT to_jsonb(r) INTO STRICT v_before FROM ingredient_warnings r WHERE id = p_id AND ingredient_id = p_ingredient_id FOR UPDATE;
  END IF;
  v_source := glowly_source(p_source_url);
  INSERT INTO ingredient_warnings(id, ingredient_id, kind, scope, severity, message, source_id) VALUES (coalesce(p_id, gen_random_uuid()), p_ingredient_id, p_kind, nullif(btrim(p_scope), ''), p_severity, p_message, v_source)
    ON CONFLICT (id) DO UPDATE SET kind = excluded.kind, scope = excluded.scope, severity = excluded.severity, message = excluded.message, source_id = excluded.source_id RETURNING id INTO v_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_ingredient_id, 'upsert_warning', v_before, (SELECT to_jsonb(r) FROM ingredient_warnings r WHERE id = v_id), v_actor, NULL);
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION upsert_ingredient_regulation(p_id uuid, p_ingredient_id uuid, p_authority text, p_status text, p_annex_ref text, p_max_concentration text, p_conditions text, p_source_url text DEFAULT NULL, p_checked_at date DEFAULT CURRENT_DATE) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb; v_source uuid; v_id uuid;
BEGIN
  PERFORM glowly_active_ingredient(p_ingredient_id);
  IF p_id IS NOT NULL THEN
    SELECT to_jsonb(r) INTO STRICT v_before FROM ingredient_regulations r WHERE id = p_id AND ingredient_id = p_ingredient_id FOR UPDATE;
  END IF;
  v_source := glowly_source(p_source_url);
  INSERT INTO ingredient_regulations(id, ingredient_id, authority, status, annex_ref, max_concentration, conditions, source_id, checked_at) VALUES (coalesce(p_id, gen_random_uuid()), p_ingredient_id, p_authority, p_status, p_annex_ref, p_max_concentration, p_conditions, v_source, p_checked_at)
    ON CONFLICT (id) DO UPDATE SET authority = excluded.authority, status = excluded.status, annex_ref = excluded.annex_ref, max_concentration = excluded.max_concentration, conditions = excluded.conditions, source_id = excluded.source_id, checked_at = excluded.checked_at RETURNING id INTO v_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_ingredient_id, 'upsert_regulation', v_before, (SELECT to_jsonb(r) FROM ingredient_regulations r WHERE id = v_id), v_actor, NULL);
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION create_brand(p_name text, p_website text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_id uuid; v_before jsonb;
BEGIN
  SELECT to_jsonb(b) INTO v_before FROM brands b WHERE lower(name) = lower(btrim(p_name)) FOR UPDATE;
  INSERT INTO brands(name, website) VALUES (btrim(p_name), nullif(btrim(p_website), ''))
    ON CONFLICT (lower(name)) DO UPDATE SET name = brands.name RETURNING id INTO v_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('brand', v_id, 'create', v_before, (SELECT to_jsonb(b) FROM brands b WHERE id = v_id), v_actor, NULL);
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION add_ingredient_alias(p_ingredient_id uuid, p_alias text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_id uuid; v_before jsonb;
BEGIN
  PERFORM glowly_active_ingredient(p_ingredient_id);
  SELECT to_jsonb(a) INTO v_before FROM ingredient_aliases a WHERE ingredient_id = p_ingredient_id AND alias_normalized = inci_normalize(p_alias) FOR UPDATE;
  INSERT INTO ingredient_aliases(ingredient_id, alias, alias_normalized) VALUES (p_ingredient_id, btrim(p_alias), inci_normalize(p_alias))
    ON CONFLICT (alias_normalized, ingredient_id) DO UPDATE SET alias = excluded.alias RETURNING id INTO v_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_ingredient_id, 'add_alias', v_before, (SELECT to_jsonb(a) FROM ingredient_aliases a WHERE id = v_id), v_actor, NULL);
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION upsert_tag(p_type text, p_label text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_id uuid; v_before jsonb;
BEGIN
  SELECT to_jsonb(t) INTO v_before FROM tags t WHERE type = p_type AND label = btrim(p_label) FOR UPDATE;
  INSERT INTO tags(type, label) VALUES (p_type, btrim(p_label)) ON CONFLICT (type, label) DO UPDATE SET label = excluded.label RETURNING id INTO v_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('tag', v_id, 'upsert', v_before, (SELECT to_jsonb(t) FROM tags t WHERE id = v_id), v_actor, NULL);
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION add_ingredient_source(p_ingredient_id uuid, p_url text, p_title text, p_supports text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_source uuid; v_before jsonb;
BEGIN
  PERFORM glowly_active_ingredient(p_ingredient_id);
  v_source := glowly_source(p_url, p_title);
  SELECT to_jsonb(s) INTO v_before FROM ingredient_sources s WHERE ingredient_id = p_ingredient_id AND source_id = v_source AND supports = p_supports FOR UPDATE;
  INSERT INTO ingredient_sources VALUES (p_ingredient_id, v_source, p_supports) ON CONFLICT DO NOTHING;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('ingredient', p_ingredient_id, 'add_source', v_before, (SELECT to_jsonb(s) FROM ingredient_sources s WHERE ingredient_id = p_ingredient_id AND source_id = v_source AND supports = p_supports), v_actor, NULL);
  RETURN v_source;
END;
$$;

CREATE TABLE public.ingredient_interactions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  ingredient_a_id uuid NOT NULL REFERENCES public.ingredients(id) ON DELETE CASCADE,
  ingredient_b_id uuid NOT NULL REFERENCES public.ingredients(id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('avoid','caution','works_well')),
  message text NOT NULL CHECK (btrim(message) <> ''),
  source_id uuid REFERENCES public.sources(id) ON DELETE SET NULL,
  CHECK (ingredient_a_id < ingredient_b_id),
  UNIQUE (ingredient_a_id, ingredient_b_id)
);
CREATE INDEX ingredient_interactions_b ON public.ingredient_interactions(ingredient_b_id);
ALTER TABLE public.ingredient_interactions ENABLE ROW LEVEL SECURITY;
CREATE POLICY catalog_read ON public.ingredient_interactions FOR SELECT TO anon, authenticated, service_role USING (true);
GRANT SELECT ON public.ingredient_interactions TO anon, authenticated, service_role;

CREATE FUNCTION public.upsert_ingredient_interaction(p_ingredient_a_id uuid, p_ingredient_b_id uuid, p_kind text, p_message text, p_source_url text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_a uuid := least(p_ingredient_a_id, p_ingredient_b_id); v_b uuid := greatest(p_ingredient_a_id, p_ingredient_b_id); v_before jsonb; v_row ingredient_interactions;
BEGIN
  IF p_ingredient_a_id IS NULL OR p_ingredient_b_id IS NULL OR p_ingredient_a_id = p_ingredient_b_id THEN RAISE EXCEPTION 'distinct ingredients required'; END IF;
  PERFORM glowly_active_ingredient(v_a);
  PERFORM glowly_active_ingredient(v_b);
  SELECT to_jsonb(i) INTO v_before FROM ingredient_interactions i WHERE ingredient_a_id = v_a AND ingredient_b_id = v_b FOR UPDATE;
  INSERT INTO ingredient_interactions(ingredient_a_id, ingredient_b_id, kind, message, source_id)
    VALUES (v_a, v_b, p_kind, btrim(p_message), glowly_source(p_source_url))
    ON CONFLICT (ingredient_a_id, ingredient_b_id) DO UPDATE SET kind = excluded.kind, message = excluded.message, source_id = excluded.source_id RETURNING * INTO v_row;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor)
    VALUES ('ingredient_interaction', v_row.id, 'upsert', v_before, to_jsonb(v_row), v_actor);
  RETURN v_row.id;
END;
$$;

CREATE FUNCTION public.delete_ingredient_interaction(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_row ingredient_interactions;
BEGIN
  SELECT * INTO STRICT v_row FROM ingredient_interactions WHERE id = p_id FOR UPDATE;
  PERFORM glowly_active_ingredient(v_row.ingredient_a_id);
  PERFORM glowly_active_ingredient(v_row.ingredient_b_id);
  DELETE FROM ingredient_interactions WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", actor) VALUES ('ingredient_interaction', p_id, 'delete', to_jsonb(v_row), v_actor);
END;
$$;

CREATE OR REPLACE FUNCTION merge_ingredient(p_source uuid, p_target uuid, p_reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); i ingredients;
BEGIN
  IF p_source = p_target OR coalesce(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'distinct ingredients and reason required'; END IF;
  PERFORM 1 FROM ingredients WHERE id IN (p_source, p_target) ORDER BY id FOR UPDATE;
  SELECT * INTO STRICT i FROM ingredients WHERE id = p_source;
  IF i.merged_into_id IS NOT NULL OR NOT EXISTS (SELECT 1 FROM ingredients WHERE id = p_target AND merged_into_id IS NULL) THEN RAISE EXCEPTION 'choose active ingredients'; END IF;
  DELETE FROM ingredient_interactions WHERE (ingredient_a_id = p_source AND ingredient_b_id = p_target) OR (ingredient_a_id = p_target AND ingredient_b_id = p_source);
  DELETE FROM ingredient_interactions s WHERE p_source IN (s.ingredient_a_id, s.ingredient_b_id) AND EXISTS (
    SELECT 1 FROM ingredient_interactions t WHERE t.ingredient_a_id = least(p_target, CASE WHEN s.ingredient_a_id = p_source THEN s.ingredient_b_id ELSE s.ingredient_a_id END)
      AND t.ingredient_b_id = greatest(p_target, CASE WHEN s.ingredient_a_id = p_source THEN s.ingredient_b_id ELSE s.ingredient_a_id END));
  UPDATE ingredient_interactions SET ingredient_a_id = least(p_target, CASE WHEN ingredient_a_id = p_source THEN ingredient_b_id ELSE ingredient_a_id END),
    ingredient_b_id = greatest(p_target, CASE WHEN ingredient_a_id = p_source THEN ingredient_b_id ELSE ingredient_a_id END) WHERE p_source IN (ingredient_a_id, ingredient_b_id);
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

CREATE FUNCTION public.add_submission_token(p_submission_id uuid, p_raw_text text, p_ingredient_id uuid DEFAULT NULL, p_resolution text DEFAULT 'new') RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_position int; v_row submission_tokens;
BEGIN
  PERFORM 1 FROM submissions WHERE id = p_submission_id AND status IN ('ready','pending') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ready or pending submission required'; END IF;
  IF p_ingredient_id IS NOT NULL THEN PERFORM glowly_active_ingredient(p_ingredient_id); END IF;
  IF p_resolution = 'matched' AND p_ingredient_id IS NULL THEN RAISE EXCEPTION 'matched token requires ingredient'; END IF;
  SELECT coalesce(max(position), -1) + 1 INTO v_position FROM submission_tokens WHERE submission_id = p_submission_id;
  INSERT INTO submission_tokens(submission_id, position, raw_text, normalized, ingredient_id, resolution)
    VALUES (p_submission_id, v_position, btrim(p_raw_text), inci_normalize(p_raw_text), p_ingredient_id,
      CASE WHEN p_ingredient_id IS NOT NULL AND p_resolution = 'new' THEN 'matched' ELSE p_resolution END) RETURNING * INTO v_row;
  INSERT INTO audit_log(entity_type, entity_id, action, "after", actor) VALUES ('submission', p_submission_id, 'add_token', to_jsonb(v_row), v_actor);
  RETURN v_position;
END;
$$;

CREATE FUNCTION public.delete_submission_token(p_submission_id uuid, p_position int) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_row submission_tokens;
BEGIN
  PERFORM 1 FROM submissions WHERE id = p_submission_id AND status IN ('ready','pending') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ready or pending submission required'; END IF;
  DELETE FROM submission_tokens WHERE submission_id = p_submission_id AND position = p_position RETURNING * INTO STRICT v_row;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", actor) VALUES ('submission', p_submission_id, 'delete_token', to_jsonb(v_row), v_actor);
END;
$$;

CREATE OR REPLACE FUNCTION create_ingredient_draft(p_ingredient_id uuid, p_proposal jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid; v_id uuid; item jsonb;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN v_actor := require_glowly_curator(); END IF;
  PERFORM 1 FROM ingredients WHERE id = p_ingredient_id AND verified_at IS NOT NULL AND merged_into_id IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'draft requires verified active ingredient'; END IF;
  IF jsonb_typeof(p_proposal) <> 'array' OR jsonb_array_length(p_proposal) = 0 THEN RAISE EXCEPTION 'proposal items required'; END IF;
  FOR item IN SELECT value FROM jsonb_array_elements(p_proposal) LOOP
    IF nullif(btrim(item->>'source_url'), '') IS NOT NULL AND btrim(item->>'source_url') !~ '^https?://[^/[:space:]]+(/[^[:space:]]*)?$' THEN RAISE EXCEPTION 'invalid source URL'; END IF;
  END LOOP;
  IF v_actor IS NULL AND EXISTS (SELECT 1 FROM ingredient_drafts WHERE ingredient_id = p_ingredient_id AND status = 'pending') THEN RETURN NULL; END IF;
  INSERT INTO ingredient_drafts(ingredient_id, proposal, created_by) VALUES (p_ingredient_id, p_proposal, v_actor) RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION publish_ingredient_draft(p_id uuid, p_items jsonb DEFAULT NULL) RETURNS void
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
    v_source := glowly_source(item->>'source_url', item->>'source_title');
    v_supports := 'rating';
    CASE item->>'kind'
      WHEN 'identity' THEN
        UPDATE ingredients SET cas_no = coalesce(nullif(btrim(item->>'cas_no'), ''), cas_no), ec_no = coalesce(nullif(btrim(item->>'ec_no'), ''), ec_no) WHERE id = d.ingredient_id;
      WHEN 'alias' THEN
        INSERT INTO ingredient_aliases(ingredient_id, alias, alias_normalized) VALUES (d.ingredient_id, btrim(item->>'alias'), inci_normalize(item->>'alias')) ON CONFLICT DO NOTHING;
      WHEN 'interaction' THEN
        v_ref := (item->>'other_ingredient_id')::uuid;
        IF NOT EXISTS (SELECT 1 FROM ingredients WHERE id = v_ref AND verified_at IS NOT NULL AND merged_into_id IS NULL) THEN RAISE EXCEPTION 'pairing requires verified active ingredient'; END IF;
        IF v_ref = d.ingredient_id THEN RAISE EXCEPTION 'distinct ingredients required'; END IF;
        INSERT INTO ingredient_interactions(ingredient_a_id, ingredient_b_id, kind, message, source_id)
          VALUES (least(d.ingredient_id, v_ref), greatest(d.ingredient_id, v_ref), item->>'interaction_kind', item->>'message', v_source)
          ON CONFLICT (ingredient_a_id, ingredient_b_id) DO UPDATE SET kind = excluded.kind, message = excluded.message, source_id = excluded.source_id;
      WHEN 'profile' THEN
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
      WHEN 'note' THEN
        INSERT INTO ingredient_notes(ingredient_id, kind, body, sort_order, source_id)
          VALUES (d.ingredient_id, item->>'note_kind',
            item->>'body', coalesce((item->>'sort_order')::int, 0), v_source);
        v_supports := 'rating';
      WHEN 'warning' THEN
        INSERT INTO ingredient_warnings(ingredient_id, kind, scope, severity, message, source_id)
          VALUES (d.ingredient_id, item->>'warning_kind', nullif(btrim(item->>'scope'), ''), item->>'severity', item->>'message', v_source);
        v_supports := 'rating';
      WHEN 'regulation' THEN
        INSERT INTO ingredient_regulations(ingredient_id, authority, status, annex_ref, max_concentration, conditions, source_id, checked_at)
          VALUES (d.ingredient_id, item->>'authority', item->>'status', item->>'annex_ref', item->>'max_concentration',
            item->>'conditions', v_source, (item->>'checked_at')::date);
        v_supports := 'regulation';
      ELSE RAISE EXCEPTION 'unknown proposal item kind';
    END CASE;
    IF v_source IS NOT NULL THEN
      INSERT INTO ingredient_sources VALUES (d.ingredient_id, v_source, v_supports) ON CONFLICT DO NOTHING;
    END IF;
  END LOOP;
  UPDATE ingredient_drafts SET status = 'published', proposal = v_items, reviewed_by = v_actor, reviewed_at = now() WHERE id = p_id;
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor)
    VALUES ('ingredient', d.ingredient_id, 'publish_draft', to_jsonb(d), jsonb_build_object('draft_id', p_id, 'items', v_items), v_actor);
END;
$$;

CREATE FUNCTION public.glowly_audit_payload() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
DECLARE v_suffix text; v_row jsonb;
BEGIN
  IF NEW.entity_type = 'ingredient' THEN
    v_suffix := CASE NEW.action
      WHEN 'add_alias' THEN 'alias' WHEN 'remove_alias' THEN 'alias'
      WHEN 'upsert_profile' THEN 'profile' WHEN 'delete_profile' THEN 'profile'
      WHEN 'set_functions' THEN 'function' WHEN 'set_tags' THEN 'tag'
      WHEN 'upsert_note' THEN 'note' WHEN 'delete_note' THEN 'note'
      WHEN 'upsert_warning' THEN 'warning' WHEN 'delete_warning' THEN 'warning'
      WHEN 'upsert_regulation' THEN 'regulation' WHEN 'delete_regulation' THEN 'regulation'
      WHEN 'add_source' THEN 'source' WHEN 'remove_source' THEN 'source' END;
    IF v_suffix IS NOT NULL THEN
      NEW.entity_type := 'ingredient_' || v_suffix;
      v_row := coalesce(NEW."after", NEW."before");
      NEW.entity_id := coalesce((v_row->>'id')::uuid, NEW.entity_id);
    END IF;
  END IF;
  NEW.payload := NEW.payload || jsonb_build_object('before', NEW."before", 'after', NEW."after");
  RETURN NEW;
END;
$$;
CREATE TRIGGER audit_log_payload BEFORE INSERT ON public.audit_log FOR EACH ROW EXECUTE FUNCTION public.glowly_audit_payload();

CREATE OR REPLACE FUNCTION update_formula_ingredients(p_formula_id uuid, p_items jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); v_before jsonb; v_product uuid;
BEGIN
  SELECT product_id INTO STRICT v_product FROM product_formulas WHERE id = p_formula_id;
  PERFORM 1 FROM products WHERE id = v_product FOR UPDATE;
  PERFORM 1 FROM product_formulas WHERE id = p_formula_id AND is_current FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'only current formulas are editable'; END IF;
  SELECT to_jsonb(f) || jsonb_build_object('items', coalesce((SELECT jsonb_agg(to_jsonb(pi) ORDER BY position) FROM product_ingredients pi WHERE formula_id = p_formula_id), '[]'::jsonb)) INTO v_before FROM product_formulas f WHERE id = p_formula_id;
  PERFORM glowly_formula_items(p_formula_id, p_items, false);
  INSERT INTO audit_log(entity_type, entity_id, action, "before", "after", actor, reason)
    VALUES ('product_formula', p_formula_id, 'edit_formula', v_before, (SELECT to_jsonb(f) || jsonb_build_object('items', coalesce((SELECT jsonb_agg(to_jsonb(pi) ORDER BY position) FROM product_ingredients pi WHERE formula_id = p_formula_id), '[]'::jsonb)) FROM product_formulas f WHERE id = p_formula_id), v_actor, NULL);
END;
$$;

CREATE FUNCTION public.undo_audit_log_entry(p_audit_id uuid, p_reason text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := require_glowly_curator(); a audit_log; v_table text; v_key jsonb; v_current jsonb; v_columns text; v_assignments text; v_id uuid; v_ref record; v_has_reference boolean;
BEGIN
  SELECT * INTO STRICT a FROM audit_log WHERE id = p_audit_id FOR UPDATE;
  IF EXISTS (SELECT 1 FROM audit_log WHERE action = 'undo' AND payload->>'reverted_audit_id' = p_audit_id::text) THEN RAISE EXCEPTION 'audit entry already undone'; END IF;
  IF a.action NOT IN ('create','update','upsert','delete','rename','unverify','edit_formula','add_alias','remove_alias','upsert_profile','delete_profile','set_functions','set_tags','upsert_note','delete_note','upsert_warning','delete_warning','upsert_regulation','delete_regulation','add_source','remove_source') THEN
    RAISE EXCEPTION 'action % is not auto-reversible', a.action;
  END IF;
  v_table := CASE a.entity_type
    WHEN 'brand' THEN 'brands' WHEN 'product' THEN 'products' WHEN 'product_formula' THEN 'product_formulas'
    WHEN 'ingredient' THEN 'ingredients' WHEN 'ingredient_profile' THEN 'ingredient_profiles'
    WHEN 'ingredient_alias' THEN 'ingredient_aliases' WHEN 'ingredient_function' THEN 'ingredient_functions'
    WHEN 'ingredient_tag' THEN 'ingredient_tags' WHEN 'ingredient_note' THEN 'ingredient_notes'
    WHEN 'ingredient_warning' THEN 'ingredient_warnings' WHEN 'ingredient_regulation' THEN 'ingredient_regulations'
    WHEN 'ingredient_source' THEN 'ingredient_sources' WHEN 'ingredient_interaction' THEN 'ingredient_interactions'
    WHEN 'tag' THEN 'tags' WHEN 'function' THEN 'functions' END;
  IF v_table IS NULL OR (a."before" IS NULL AND a."after" IS NULL) THEN RAISE EXCEPTION 'entry lacks a reversible catalog snapshot'; END IF;
  IF a.entity_type = 'product_formula' AND a.action = 'edit_formula' THEN
    PERFORM 1 FROM product_formulas WHERE id = a.entity_id FOR UPDATE;
    SELECT to_jsonb(f) || jsonb_build_object('items', coalesce((SELECT jsonb_agg(to_jsonb(pi) ORDER BY position) FROM product_ingredients pi WHERE formula_id = a.entity_id), '[]'::jsonb)) INTO v_current FROM product_formulas f WHERE id = a.entity_id;
    IF v_current IS DISTINCT FROM a."after" THEN RAISE EXCEPTION 'record changed since audit entry'; END IF;
    PERFORM glowly_formula_items(a.entity_id, a."before"->'items', false);
  ELSIF a.action IN ('set_functions','set_tags') THEN
    PERFORM glowly_active_ingredient(a.entity_id);
    EXECUTE format('SELECT jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text) FROM public.%I t WHERE ingredient_id = $1', v_table) INTO v_current USING a.entity_id;
    IF v_current IS DISTINCT FROM (SELECT jsonb_agg(value ORDER BY value::text) FROM jsonb_array_elements(a."after")) THEN RAISE EXCEPTION 'record changed since audit entry'; END IF;
    EXECUTE format('DELETE FROM public.%I WHERE ingredient_id = $1', v_table) USING a.entity_id;
    EXECUTE format('INSERT INTO public.%I SELECT * FROM jsonb_populate_recordset(NULL::public.%I, $1)', v_table, v_table) USING coalesce(a."before", '[]'::jsonb);
  ELSE
    SELECT jsonb_object_agg(att.attname, coalesce(a."after", a."before")->att.attname) INTO v_key
      FROM pg_index idx JOIN pg_attribute att ON att.attrelid = idx.indrelid AND att.attnum = ANY(idx.indkey)
      WHERE idx.indrelid = format('public.%I', v_table)::regclass AND idx.indisprimary;
    IF jsonb_typeof(coalesce(a."after", a."before")) <> 'object' OR (SELECT count(*) FROM jsonb_object_keys(coalesce(a."after", a."before"))) <> (SELECT count(*) FROM pg_attribute WHERE attrelid = format('public.%I', v_table)::regclass AND attnum > 0 AND NOT attisdropped) THEN RAISE EXCEPTION 'entry lacks full row snapshot'; END IF;
    IF v_key IS NULL OR EXISTS (SELECT 1 FROM jsonb_each(v_key) WHERE value = 'null'::jsonb) THEN RAISE EXCEPTION 'entry lacks primary key snapshot'; END IF;
    EXECUTE format('SELECT to_jsonb(t) FROM public.%I t WHERE to_jsonb(t) @> $1 FOR UPDATE', v_table) INTO v_current USING v_key;
    IF v_current IS DISTINCT FROM a."after" THEN RAISE EXCEPTION 'record changed since audit entry'; END IF;
    IF a."before" IS NULL THEN
      FOR v_ref IN SELECT c.conrelid::regclass AS relation, string_agg(format('r.%I = t.%I', child.attname, parent.attname), ' AND ') AS predicate
        FROM pg_constraint c JOIN LATERAL unnest(c.conkey, c.confkey) AS keys(child_num, parent_num) ON true
        JOIN pg_attribute child ON child.attrelid = c.conrelid AND child.attnum = keys.child_num
        JOIN pg_attribute parent ON parent.attrelid = c.confrelid AND parent.attnum = keys.parent_num
        WHERE c.contype = 'f' AND c.confrelid = format('public.%I', v_table)::regclass
        GROUP BY c.oid, c.conrelid LOOP
        EXECUTE format('SELECT EXISTS (SELECT 1 FROM %s r JOIN public.%I t ON %s WHERE to_jsonb(t) @> $1)', v_ref.relation, v_table, v_ref.predicate) INTO v_has_reference USING v_key;
        IF v_has_reference THEN RAISE EXCEPTION 'cannot undo insert while dependent records exist'; END IF;
      END LOOP;
      EXECUTE format('DELETE FROM public.%I t WHERE to_jsonb(t) @> $1', v_table) USING v_key;
    ELSE
      SELECT string_agg(format('%I', attname), ', '), string_agg(format('%1$I = restored.%1$I', attname), ', ') INTO v_columns, v_assignments
        FROM pg_attribute WHERE attrelid = format('public.%I', v_table)::regclass AND attnum > 0 AND NOT attisdropped;
      IF v_current IS NULL THEN
        EXECUTE format('INSERT INTO public.%I (%s) SELECT %s FROM jsonb_populate_record(NULL::public.%I, $1)', v_table, v_columns, v_columns, v_table) USING a."before";
      ELSE
        EXECUTE format('UPDATE public.%I t SET %s FROM jsonb_populate_record(NULL::public.%I, $1) restored WHERE to_jsonb(t) @> $2', v_table, v_assignments, v_table) USING a."before", v_key;
      END IF;
    END IF;
  END IF;
  INSERT INTO audit_log(entity_type, entity_id, action, actor, reason, "before", "after", payload)
    VALUES (a.entity_type, a.entity_id, 'undo', v_actor, nullif(btrim(p_reason), ''), a."after", a."before",
      jsonb_build_object('reverted_audit_id', p_audit_id, 'reason', nullif(btrim(p_reason), ''))) RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

REVOKE ALL ON FUNCTION public.glowly_source(text,text) FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.create_ingredient(text,text,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_ingredient(text,text,text,text) TO authenticated;

REVOKE ALL ON FUNCTION public.update_ingredient(uuid,text,text,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.update_ingredient(uuid,text,text,text,text) TO authenticated;

REVOKE ALL ON FUNCTION public.upsert_ingredient_profile(uuid,text,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.upsert_ingredient_profile(uuid,text,text,text) TO authenticated;

REVOKE ALL ON FUNCTION public.set_ingredient_functions(uuid,uuid[],text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.set_ingredient_functions(uuid,uuid[],text) TO authenticated;

REVOKE ALL ON FUNCTION public.set_ingredient_tags(uuid,uuid[],text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.set_ingredient_tags(uuid,uuid[],text) TO authenticated;

REVOKE ALL ON FUNCTION public.upsert_ingredient_note(uuid,uuid,text,text,int,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.upsert_ingredient_note(uuid,uuid,text,text,int,text) TO authenticated;

REVOKE ALL ON FUNCTION public.upsert_ingredient_warning(uuid,uuid,text,text,text,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.upsert_ingredient_warning(uuid,uuid,text,text,text,text,text) TO authenticated;

REVOKE ALL ON FUNCTION public.upsert_ingredient_regulation(uuid,uuid,text,text,text,text,text,text,date) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.upsert_ingredient_regulation(uuid,uuid,text,text,text,text,text,text,date) TO authenticated;

REVOKE ALL ON FUNCTION public.create_brand(text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_brand(text,text) TO authenticated;

REVOKE ALL ON FUNCTION public.add_ingredient_alias(uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.add_ingredient_alias(uuid,text) TO authenticated;

REVOKE ALL ON FUNCTION public.upsert_tag(text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.upsert_tag(text,text) TO authenticated;

REVOKE ALL ON FUNCTION public.add_ingredient_source(uuid,text,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.add_ingredient_source(uuid,text,text,text) TO authenticated;

REVOKE ALL ON FUNCTION public.upsert_ingredient_interaction(uuid,uuid,text,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.upsert_ingredient_interaction(uuid,uuid,text,text,text) TO authenticated;

REVOKE ALL ON FUNCTION public.delete_ingredient_interaction(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.delete_ingredient_interaction(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.merge_ingredient(uuid,uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.merge_ingredient(uuid,uuid,text) TO authenticated;

REVOKE ALL ON FUNCTION public.add_submission_token(uuid,text,uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.add_submission_token(uuid,text,uuid,text) TO authenticated;

REVOKE ALL ON FUNCTION public.delete_submission_token(uuid,int) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.delete_submission_token(uuid,int) TO authenticated;

REVOKE ALL ON FUNCTION public.create_ingredient_draft(uuid,jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_ingredient_draft(uuid,jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_ingredient_draft(uuid,jsonb) TO service_role;

REVOKE ALL ON FUNCTION public.publish_ingredient_draft(uuid,jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.publish_ingredient_draft(uuid,jsonb) TO authenticated;

REVOKE ALL ON FUNCTION public.glowly_audit_payload() FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.undo_audit_log_entry(uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.undo_audit_log_entry(uuid,text) TO authenticated;
