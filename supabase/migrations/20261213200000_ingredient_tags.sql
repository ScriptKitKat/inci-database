CREATE TABLE ingredient_tag_catalog (
  id UUID NOT NULL UNIQUE DEFAULT gen_random_uuid(),
  slug TEXT PRIMARY KEY CHECK (length(slug) BETWEEN 1 AND 64 AND slug ~ '^[a-z][a-z0-9_]*$' AND slug !~ '_$|__'),
  label TEXT NOT NULL CHECK (btrim(label) <> ''),
  kind TEXT NOT NULL CHECK (kind IN ('watch', 'active')),
  description TEXT NOT NULL CHECK (btrim(description) <> ''),
  good_for_skin_types TEXT[] NOT NULL DEFAULT '{}' CHECK (good_for_skin_types <@ ARRAY['dry', 'oily', 'combination', 'normal']),
  caution_for_skin_types TEXT[] NOT NULL DEFAULT '{}' CHECK (caution_for_skin_types <@ ARRAY['dry', 'oily', 'combination', 'normal']),
  good_for_concerns TEXT[] NOT NULL DEFAULT '{}' CHECK (good_for_concerns <@ ARRAY['acne', 'clogged_pores', 'dark_spots', 'redness', 'dryness', 'oiliness', 'wrinkles', 'dullness']),
  caution_for_concerns TEXT[] NOT NULL DEFAULT '{}' CHECK (caution_for_concerns <@ ARRAY['acne', 'clogged_pores', 'dark_spots', 'redness', 'dryness', 'oiliness', 'wrinkles', 'dullness']),
  caution_if_sensitive BOOLEAN NOT NULL DEFAULT false,
  requires_citation BOOLEAN NOT NULL DEFAULT true,
  sort_order INTEGER NOT NULL,
  active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TRIGGER ingredient_tag_catalog_updated_at BEFORE UPDATE ON ingredient_tag_catalog
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

INSERT INTO ingredient_tag_catalog(slug, label, kind, description, good_for_skin_types, caution_for_skin_types, good_for_concerns, caution_for_concerns, caution_if_sensitive, requires_citation, sort_order) VALUES
  ('fragrance', 'Fragrance', 'watch', 'added for scent (parfum, fragrance, aroma, or a scent compound)', '{}', '{}', '{}', '{redness}', true, true, 10),
  ('fragrance_allergen', 'Fragrance allergen', 'watch', 'on the EU fragrance allergen list (Annex III) in the context', '{}', '{}', '{}', '{redness}', true, true, 20),
  ('essential_oil', 'Essential oil', 'watch', 'a plant essential oil or an oil extracted from one', '{}', '{}', '{}', '{redness}', true, true, 30),
  ('drying_alcohol', 'Drying alcohol', 'watch', 'a simple volatile alcohol such as alcohol denat., ethanol, or isopropyl alcohol; never a fatty alcohol such as cetyl, stearyl, or cetearyl alcohol', '{}', '{dry}', '{}', '{dryness}', true, true, 40),
  ('sensitizing_preservative', 'Sensitizing preservative', 'watch', 'a preservative restricted as a skin sensitizer in the context, such as methylisothiazolinone or a formaldehyde releaser', '{}', '{}', '{}', '{}', true, true, 50),
  ('pore_clogging', 'Pore-clogging', 'watch', 'only when a cited comedogenicity study in the context lists this ingredient', '{}', '{oily}', '{}', '{acne,clogged_pores}', false, true, 60),
  ('exfoliating_acid', 'Exfoliating acid', 'active', 'an alpha, beta, or poly hydroxy acid such as glycolic, lactic, mandelic, or salicylic acid', '{}', '{}', '{clogged_pores,acne,dullness}', '{}', true, true, 70),
  ('retinoid', 'Retinoid', 'active', 'retinol, retinal, retinyl esters, or another vitamin A derivative', '{}', '{}', '{wrinkles,dark_spots,acne}', '{}', true, true, 80),
  ('brightening', 'Brightening', 'active', 'an ingredient used to even tone, such as ascorbic acid and its derivatives, niacinamide, azelaic acid, or tranexamic acid', '{}', '{}', '{dark_spots,dullness}', '{}', false, true, 90),
  ('hydrating', 'Hydrating', 'active', 'a humectant or barrier ingredient such as glycerin, hyaluronic acid, sodium hyaluronate, or ceramides', '{dry}', '{}', '{dryness}', '{}', false, true, 100);

CREATE OR REPLACE FUNCTION ingredient_tag_source(p_source JSONB)
RETURNS JSONB LANGUAGE plpgsql IMMUTABLE SET search_path = public AS $$
DECLARE v_source JSONB;
BEGIN
  IF p_source IS NULL OR p_source = 'null'::JSONB THEN RETURN NULL; END IF;
  IF jsonb_typeof(p_source) <> 'object' THEN RAISE EXCEPTION 'tag source must be an object with name, url or reference'; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_object_keys(p_source) k WHERE k NOT IN ('name', 'url', 'reference')) THEN
    RAISE EXCEPTION 'tag source accepts only name, url and reference';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_each(p_source) e WHERE jsonb_typeof(e.value) NOT IN ('string', 'null')) THEN
    RAISE EXCEPTION 'tag source fields must be text';
  END IF;
  SELECT jsonb_object_agg(key, btrim(value)) INTO v_source
    FROM jsonb_each_text(p_source) WHERE nullif(btrim(value), '') IS NOT NULL;
  RETURN v_source;
END;
$$;

CREATE TABLE ingredient_tags (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  ingredient_id UUID NOT NULL REFERENCES ingredients(id),
  tag TEXT NOT NULL REFERENCES ingredient_tag_catalog(slug) ON UPDATE CASCADE,
  source JSONB CHECK (source IS NOT DISTINCT FROM ingredient_tag_source(source)),
  origin TEXT NOT NULL CHECK (origin IN ('import', 'llm', 'curator')),
  review_status TEXT NOT NULL DEFAULT 'draft' CHECK (review_status IN ('draft', 'published')),
  reviewed_by TEXT,
  reviewed_at TIMESTAMPTZ,
  review_note TEXT CHECK (review_note IS NULL OR (btrim(review_note) <> '' AND length(review_note) <= 200)),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (ingredient_id, tag),
  CONSTRAINT ingredient_tags_review_recorded CHECK ((review_status = 'published') = (reviewed_by IS NOT NULL AND reviewed_at IS NOT NULL)),
  CONSTRAINT ingredient_tags_published_source CHECK (review_status = 'draft' OR coalesce(source ? 'name', false))
);
CREATE INDEX ingredient_tags_tag_idx ON ingredient_tags(tag);
CREATE INDEX ingredient_tags_published_idx ON ingredient_tags(ingredient_id) WHERE review_status = 'published';

CREATE TRIGGER ingredient_tags_updated_at BEFORE UPDATE ON ingredient_tags
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

ALTER TABLE ingredient_tag_catalog ENABLE ROW LEVEL SECURITY;
ALTER TABLE ingredient_tags ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ingredient_tag_catalog, ingredient_tags FROM PUBLIC, anon, authenticated;
GRANT SELECT ON ingredient_tag_catalog, ingredient_tags TO anon, authenticated;
GRANT ALL ON ingredient_tag_catalog, ingredient_tags TO service_role;
CREATE POLICY public_read_active_tag_catalog ON ingredient_tag_catalog FOR SELECT TO anon, authenticated USING (active);
CREATE POLICY public_read_published_ingredient_tags ON ingredient_tags FOR SELECT TO anon, authenticated USING (
  review_status = 'published'
  AND EXISTS (SELECT 1 FROM ingredient_tag_catalog c WHERE c.slug = tag AND c.active)
  AND EXISTS (SELECT 1 FROM ingredients i WHERE i.id = ingredient_id AND NOT i.retired));

CREATE OR REPLACE FUNCTION ingredient_tag_snapshot(p_ingredient_id UUID, p_tag TEXT)
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  RETURN (SELECT to_jsonb(t) - 'ingredient_id' - 'updated_at' FROM ingredient_tags t WHERE ingredient_id = p_ingredient_id AND tag = p_tag);
END;
$$;

CREATE OR REPLACE FUNCTION ingredient_tag_matches(p_ingredient_id UUID, p_tag TEXT, p_snapshot JSONB)
RETURNS BOOLEAN LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  IF p_snapshot = '{}'::JSONB THEN
    RETURN NOT EXISTS (SELECT 1 FROM ingredient_tags WHERE ingredient_id = p_ingredient_id AND tag = p_tag);
  END IF;
  RETURN coalesce((SELECT ROW(t.id, t.source, t.origin, t.review_status, t.reviewed_by, t.reviewed_at, t.review_note, t.created_at)
      IS NOT DISTINCT FROM ROW(r.id, r.source, r.origin, r.review_status, r.reviewed_by, r.reviewed_at, r.review_note, r.created_at)
    FROM ingredient_tags t, jsonb_populate_record(NULL::ingredient_tags, p_snapshot) r
    WHERE t.ingredient_id = p_ingredient_id AND t.tag = p_tag), false);
END;
$$;

CREATE OR REPLACE FUNCTION restore_ingredient_tag(p_ingredient_id UUID, p_tag TEXT, p_snapshot JSONB)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  IF p_snapshot = '{}'::JSONB THEN
    DELETE FROM ingredient_tags WHERE ingredient_id = p_ingredient_id AND tag = p_tag;
    RETURN;
  END IF;
  INSERT INTO ingredient_tags(id, ingredient_id, tag, source, origin, review_status, reviewed_by, reviewed_at, review_note, created_at)
    SELECT r.id, p_ingredient_id, p_tag, r.source, r.origin, r.review_status, r.reviewed_by, r.reviewed_at, r.review_note, r.created_at
    FROM jsonb_populate_record(NULL::ingredient_tags, p_snapshot) r
    ON CONFLICT (ingredient_id, tag) DO UPDATE SET source = excluded.source, origin = excluded.origin,
      review_status = excluded.review_status, reviewed_by = excluded.reviewed_by, reviewed_at = excluded.reviewed_at, review_note = excluded.review_note;
END;
$$;

CREATE OR REPLACE FUNCTION audit_ingredient_tag(p_ingredient_id UUID, p_tag TEXT, p_action TEXT, p_actor TEXT, p_before JSONB)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  INSERT INTO curator_audit(entity_type, entity_id, action, actor, before, after, reason)
    VALUES ('ingredient', p_ingredient_id, p_action, coalesce(nullif(btrim(p_actor), ''), auth.uid()::TEXT, 'service'),
      coalesce(p_before, '{}'::JSONB), coalesce(ingredient_tag_snapshot(p_ingredient_id, p_tag), '{}'::JSONB), NULL);
END;
$$;

CREATE OR REPLACE FUNCTION lock_taggable_ingredient(p_ingredient_id UUID)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_retired BOOLEAN;
BEGIN
  PERFORM assert_curator_or_service();
  SELECT retired INTO v_retired FROM ingredients WHERE id = p_ingredient_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ingredient % not found', p_ingredient_id; END IF;
  IF v_retired THEN RAISE EXCEPTION 'retired ingredients cannot be tagged'; END IF;
END;
$$;

CREATE OR REPLACE FUNCTION upsert_ingredient_tag(p_id UUID, p_tag TEXT, p_source JSONB, p_actor TEXT DEFAULT NULL)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_tag TEXT := btrim(coalesce(p_tag, ''));
  v_source JSONB := ingredient_tag_source(p_source);
  v_before JSONB;
BEGIN
  PERFORM assert_curator_or_service();
  PERFORM lock_taggable_ingredient(p_id);
  IF NOT EXISTS (SELECT 1 FROM ingredient_tag_catalog WHERE slug = v_tag AND active) THEN RAISE EXCEPTION 'unknown or inactive tag %', v_tag; END IF;
  v_before := ingredient_tag_snapshot(p_id, v_tag);
  IF v_before->>'origin' = 'curator' AND v_before->>'review_status' = 'draft' AND v_before->'source' IS NOT DISTINCT FROM coalesce(v_source, 'null'::JSONB) THEN RETURN; END IF;
  INSERT INTO ingredient_tags(ingredient_id, tag, source, origin) VALUES (p_id, v_tag, v_source, 'curator')
    ON CONFLICT (ingredient_id, tag) DO UPDATE SET source = excluded.source, origin = 'curator', review_status = 'draft', reviewed_by = NULL, reviewed_at = NULL, review_note = NULL;
  PERFORM audit_ingredient_tag(p_id, v_tag, 'upsert_tag', p_actor, v_before);
END;
$$;

CREATE OR REPLACE FUNCTION mark_ingredient_tag_published(p_id UUID, p_tag TEXT, p_reviewer TEXT, p_note TEXT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_row ingredient_tags%ROWTYPE;
  v_catalog ingredient_tag_catalog%ROWTYPE;
  v_before JSONB;
BEGIN
  PERFORM assert_curator_or_service();
  PERFORM lock_taggable_ingredient(p_id);
  SELECT * INTO v_row FROM ingredient_tags WHERE ingredient_id = p_id AND tag = p_tag FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'tag % is not on this ingredient', p_tag; END IF;
  IF v_row.review_status = 'published' THEN RETURN; END IF;
  SELECT * INTO v_catalog FROM ingredient_tag_catalog WHERE slug = p_tag;
  IF NOT v_catalog.active THEN RAISE EXCEPTION 'tag % is inactive and cannot be published', p_tag; END IF;
  IF v_row.source->>'name' IS NULL THEN RAISE EXCEPTION 'add a source name before publishing the % tag', p_tag; END IF;
  IF v_catalog.requires_citation AND NOT v_row.source ?| ARRAY['url', 'reference'] THEN
    RAISE EXCEPTION 'the % tag needs a cited source with a url or reference before publishing', p_tag;
  END IF;
  IF p_tag = 'pore_clogging' AND concat_ws(' ', v_row.source->>'name', v_row.source->>'reference') NOT ILIKE '%comedogen%' THEN
    RAISE EXCEPTION 'the pore_clogging tag needs a cited comedogenicity study before publishing';
  END IF;
  v_before := ingredient_tag_snapshot(p_id, p_tag);
  UPDATE ingredient_tags SET review_status = 'published', reviewed_by = p_reviewer, reviewed_at = now(), review_note = p_note WHERE id = v_row.id;
  PERFORM audit_ingredient_tag(p_id, p_tag, 'publish_tag', p_reviewer, v_before);
END;
$$;

CREATE OR REPLACE FUNCTION publish_ingredient_tag(p_id UUID, p_tag TEXT, p_actor TEXT DEFAULT NULL)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  PERFORM mark_ingredient_tag_published(p_id, p_tag, coalesce(nullif(btrim(p_actor), ''), auth.uid()::TEXT, 'service'), NULL);
END;
$$;

CREATE OR REPLACE FUNCTION lock_ai_reviewable_tag(p_tag_id UUID, p_rationale TEXT)
RETURNS ingredient_tags LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_ingredient_id UUID;
  v_row ingredient_tags%ROWTYPE;
BEGIN
  IF nullif(btrim(p_rationale), '') IS NULL THEN RAISE EXCEPTION 'an AI review needs a rationale'; END IF;
  SELECT ingredient_id INTO v_ingredient_id FROM ingredient_tags WHERE id = p_tag_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'ingredient tag % not found', p_tag_id; END IF;
  PERFORM lock_taggable_ingredient(v_ingredient_id);
  SELECT * INTO v_row FROM ingredient_tags WHERE id = p_tag_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ingredient tag % not found', p_tag_id; END IF;
  IF v_row.origin = 'curator' THEN RAISE EXCEPTION 'AI review only applies to import or llm drafts'; END IF;
  RETURN v_row;
END;
$$;

CREATE OR REPLACE FUNCTION ai_publish_ingredient_tag(p_tag_id UUID, p_rationale TEXT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_row ingredient_tags%ROWTYPE := lock_ai_reviewable_tag(p_tag_id, p_rationale);
BEGIN
  PERFORM mark_ingredient_tag_published(v_row.ingredient_id, v_row.tag, 'ai-review', btrim(p_rationale));
END;
$$;

CREATE OR REPLACE FUNCTION ai_reject_ingredient_tag(p_tag_id UUID, p_rationale TEXT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_row ingredient_tags%ROWTYPE := lock_ai_reviewable_tag(p_tag_id, p_rationale);
  v_before JSONB;
BEGIN
  IF v_row.review_status = 'published' THEN RAISE EXCEPTION 'AI review cannot reject a published tag'; END IF;
  IF v_row.review_note IS NOT DISTINCT FROM btrim(p_rationale) THEN RETURN; END IF;
  v_before := ingredient_tag_snapshot(v_row.ingredient_id, v_row.tag);
  UPDATE ingredient_tags SET review_note = btrim(p_rationale) WHERE id = v_row.id;
  PERFORM audit_ingredient_tag(v_row.ingredient_id, v_row.tag, 'review_tag', 'ai-review', v_before);
END;
$$;

CREATE OR REPLACE FUNCTION unpublish_ingredient_tag(p_id UUID, p_tag TEXT, p_actor TEXT DEFAULT NULL)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_before JSONB;
BEGIN
  PERFORM assert_curator_or_service();
  PERFORM 1 FROM ingredients WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ingredient % not found', p_id; END IF;
  v_before := ingredient_tag_snapshot(p_id, p_tag);
  IF v_before IS NULL THEN RAISE EXCEPTION 'tag % is not on this ingredient', p_tag; END IF;
  IF v_before->>'review_status' = 'draft' THEN RETURN; END IF;
  UPDATE ingredient_tags SET review_status = 'draft', reviewed_by = NULL, reviewed_at = NULL, review_note = NULL WHERE ingredient_id = p_id AND tag = p_tag;
  PERFORM audit_ingredient_tag(p_id, p_tag, 'unpublish_tag', p_actor, v_before);
END;
$$;

CREATE OR REPLACE FUNCTION remove_ingredient_tag(p_id UUID, p_tag TEXT, p_actor TEXT DEFAULT NULL)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_before JSONB;
BEGIN
  PERFORM assert_curator_or_service();
  PERFORM 1 FROM ingredients WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ingredient % not found', p_id; END IF;
  v_before := ingredient_tag_snapshot(p_id, p_tag);
  IF v_before IS NULL THEN RETURN; END IF;
  IF v_before->>'review_status' = 'published' THEN RAISE EXCEPTION 'unpublish the % tag before removing it', p_tag; END IF;
  DELETE FROM ingredient_tags WHERE ingredient_id = p_id AND tag = p_tag;
  PERFORM audit_ingredient_tag(p_id, p_tag, 'remove_tag', p_actor, v_before);
END;
$$;

CREATE OR REPLACE FUNCTION ingredient_tag_catalog_snapshot(p_slug TEXT)
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  RETURN (SELECT to_jsonb(c) - 'id' - 'created_at' - 'updated_at' FROM ingredient_tag_catalog c WHERE slug = p_slug);
END;
$$;

CREATE OR REPLACE FUNCTION save_ingredient_tag_catalog_entry(
  p_slug TEXT, p_label TEXT, p_kind TEXT, p_description TEXT,
  p_good_for_skin_types TEXT[], p_caution_for_skin_types TEXT[], p_good_for_concerns TEXT[], p_caution_for_concerns TEXT[],
  p_caution_if_sensitive BOOLEAN, p_requires_citation BOOLEAN, p_sort_order INTEGER, p_active BOOLEAN, p_actor TEXT DEFAULT NULL)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_slug TEXT := btrim(coalesce(p_slug, ''));
  v_before JSONB;
  v_after JSONB;
BEGIN
  PERFORM assert_curator_or_service();
  LOCK TABLE ingredient_tag_catalog IN SHARE ROW EXCLUSIVE MODE;
  v_before := ingredient_tag_catalog_snapshot(v_slug);
  INSERT INTO ingredient_tag_catalog(slug, label, kind, description, good_for_skin_types, caution_for_skin_types, good_for_concerns, caution_for_concerns,
      caution_if_sensitive, requires_citation, sort_order, active)
    VALUES (v_slug, btrim(p_label), p_kind, btrim(p_description), coalesce(p_good_for_skin_types, '{}'), coalesce(p_caution_for_skin_types, '{}'),
      coalesce(p_good_for_concerns, '{}'), coalesce(p_caution_for_concerns, '{}'), p_caution_if_sensitive, p_requires_citation, p_sort_order, p_active)
    ON CONFLICT (slug) DO UPDATE SET label = excluded.label, kind = excluded.kind, description = excluded.description,
      good_for_skin_types = excluded.good_for_skin_types, caution_for_skin_types = excluded.caution_for_skin_types,
      good_for_concerns = excluded.good_for_concerns, caution_for_concerns = excluded.caution_for_concerns,
      caution_if_sensitive = excluded.caution_if_sensitive, requires_citation = excluded.requires_citation,
      sort_order = excluded.sort_order, active = excluded.active;
  v_after := ingredient_tag_catalog_snapshot(v_slug);
  IF v_before = v_after THEN RETURN; END IF;
  INSERT INTO curator_audit(entity_type, entity_id, action, actor, before, after, reason)
    VALUES ('ingredient_tag', (SELECT id FROM ingredient_tag_catalog WHERE slug = v_slug), CASE WHEN v_before IS NULL THEN 'create' ELSE 'update' END,
      coalesce(nullif(btrim(p_actor), ''), auth.uid()::TEXT, 'service'), coalesce(v_before, '{}'::JSONB), v_after, NULL);
END;
$$;

CREATE OR REPLACE FUNCTION ingredient_tag_candidates(p_limit INTEGER, p_names TEXT[])
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  IF p_limit IS NULL OR p_limit < 0 THEN RAISE EXCEPTION 'limit must be zero or more'; END IF;
  RETURN (
    WITH usage AS (
      SELECT pi.ingredient_id, count(*) AS product_count
      FROM product_ingredients pi
      JOIN products p ON p.id = pi.product_id AND p.published
      JOIN ingredients i ON i.id = pi.ingredient_id AND NOT i.retired
      GROUP BY pi.ingredient_id),
    top_used AS (
      SELECT u.ingredient_id FROM usage u JOIN ingredients i ON i.id = u.ingredient_id
      ORDER BY u.product_count DESC, i.inci_name, i.id LIMIT p_limit),
    names AS (
      SELECT n.name, inci_normalize(n.name) AS normalized, n.ord
      FROM unnest(coalesce(p_names, '{}')) WITH ORDINALITY n(name, ord)),
    name_hits AS (
      SELECT i.id AS ingredient_id, n.name, n.ord, 0 AS via FROM names n JOIN ingredients i ON i.normalized_name = n.normalized AND NOT i.retired
      UNION ALL
      SELECT x.ingredient_id, n.name, n.ord, 1 FROM names n
        JOIN ingredient_aliases x ON x.normalized_alias = n.normalized
        JOIN ingredients i ON i.id = x.ingredient_id AND NOT i.retired),
    name_matches AS (
      SELECT ingredient_id, jsonb_agg(name ORDER BY via, ord) AS names
      FROM (SELECT DISTINCT ON (ingredient_id, ord) ingredient_id, name, ord, via FROM name_hits ORDER BY ingredient_id, ord, via) h
      GROUP BY ingredient_id),
    candidates AS (
      SELECT ingredient_id FROM top_used UNION SELECT ingredient_id FROM name_matches)
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'ingredient_id', i.id,
        'inci_name', i.inci_name,
        'product_count', coalesce(u.product_count, 0),
        'aliases', to_jsonb(ARRAY(SELECT a.alias FROM ingredient_aliases a WHERE a.ingredient_id = i.id ORDER BY a.alias, a.language)),
        'functions', to_jsonb(coalesce(info.functions, '{}')),
        'cosing_information', coalesce(info.cosing_information, '{}'::JSONB),
        'matched_names', coalesce(m.names, '[]'::JSONB))
      ORDER BY coalesce(u.product_count, 0) DESC, i.inci_name, i.id), '[]'::JSONB)
    FROM candidates c
    JOIN ingredients i ON i.id = c.ingredient_id
    LEFT JOIN usage u ON u.ingredient_id = i.id
    LEFT JOIN name_matches m ON m.ingredient_id = i.id
    LEFT JOIN ingredient_information info ON info.ingredient_id = i.id);
END;
$$;

CREATE OR REPLACE FUNCTION ingredient_tag_review_candidates()
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM assert_curator_or_service();
  RETURN (
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'tag_id', t.id,
        'ingredient_id', i.id,
        'inci_name', i.inci_name,
        'aliases', to_jsonb(ARRAY(SELECT a.alias FROM ingredient_aliases a WHERE a.ingredient_id = i.id ORDER BY a.alias, a.language)),
        'functions', to_jsonb(coalesce(info.functions, '{}')),
        'cosing_information', coalesce(info.cosing_information, '{}'::JSONB),
        'tag', t.tag,
        'tag_description', c.description,
        'origin', t.origin,
        'source', t.source)
      ORDER BY i.inci_name, t.tag, t.id), '[]'::JSONB)
    FROM ingredient_tags t
    JOIN ingredients i ON i.id = t.ingredient_id AND NOT i.retired
    JOIN ingredient_tag_catalog c ON c.slug = t.tag AND c.active
    LEFT JOIN ingredient_information info ON info.ingredient_id = i.id
    WHERE t.review_status = 'draft' AND t.origin = 'llm');
END;
$$;

CREATE OR REPLACE FUNCTION propose_ingredient_tags(p_origin TEXT, p_tags JSONB)
RETURNS INTEGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_inserted INTEGER;
BEGIN
  PERFORM assert_curator_or_service();
  IF p_origin IS NULL OR p_origin NOT IN ('import', 'llm') THEN RAISE EXCEPTION 'proposed tags must come from import or llm'; END IF;
  IF p_tags IS NULL OR jsonb_typeof(p_tags) <> 'array' THEN RAISE EXCEPTION 'proposed tags must be an array'; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_tags) r(ingredient_id UUID)
    WHERE NOT EXISTS (SELECT 1 FROM ingredients i WHERE i.id = r.ingredient_id AND NOT i.retired)) THEN
    RAISE EXCEPTION 'proposed tags must reference active ingredients';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_tags) r(tag TEXT)
    WHERE NOT EXISTS (SELECT 1 FROM ingredient_tag_catalog c WHERE c.slug = r.tag AND c.active)) THEN
    RAISE EXCEPTION 'proposed tags must use active catalog tags';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_tags) r(source JSONB) WHERE ingredient_tag_source(r.source)->>'name' IS NULL) THEN
    RAISE EXCEPTION 'proposed tags must name their source';
  END IF;
  INSERT INTO ingredient_tags(ingredient_id, tag, source, origin)
    SELECT r.ingredient_id, r.tag, ingredient_tag_source(r.source), p_origin
    FROM jsonb_to_recordset(p_tags) r(ingredient_id UUID, tag TEXT, source JSONB)
    ON CONFLICT (ingredient_id, tag) DO NOTHING;
  GET DIAGNOSTICS v_inserted = ROW_COUNT;
  RETURN v_inserted;
END;
$$;

CREATE OR REPLACE FUNCTION publish_import_ingredient_tags(p_tags JSONB)
RETURNS INTEGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_item RECORD;
  v_row ingredient_tags%ROWTYPE;
  v_published INTEGER := 0;
BEGIN
  PERFORM assert_curator_or_service();
  IF p_tags IS NULL OR jsonb_typeof(p_tags) <> 'array' THEN RAISE EXCEPTION 'tags to publish must be an array'; END IF;
  FOR v_item IN
    SELECT DISTINCT r.ingredient_id, btrim(r.tag) AS tag
    FROM jsonb_to_recordset(p_tags) r(ingredient_id UUID, tag TEXT)
    WHERE r.ingredient_id IS NOT NULL AND nullif(btrim(r.tag), '') IS NOT NULL
    ORDER BY r.ingredient_id, btrim(r.tag)
  LOOP
    SELECT * INTO v_row FROM ingredient_tags WHERE ingredient_id = v_item.ingredient_id AND tag = v_item.tag;
    IF NOT FOUND OR v_row.origin <> 'import' OR v_row.review_status <> 'draft' THEN CONTINUE; END IF;
    PERFORM mark_ingredient_tag_published(
      v_row.ingredient_id,
      v_row.tag,
      'import',
      left('Deterministic match against ' || coalesce(v_row.source->>'name', ''), 200)
    );
    v_published := v_published + 1;
  END LOOP;
  RETURN v_published;
END;
$$;

CREATE OR REPLACE FUNCTION curator_undo_plan(p_audit_id UUID)
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  a curator_audit%ROWTYPE;
  v_entity TEXT;
  v_table TEXT;
  v_key TEXT := 'id';
  v_columns TEXT[];
  v_restore JSONB;
  v_after JSONB;
  v_match BOOLEAN;
  v_alias_audit_id UUID;
  v_ids UUID[];
  v_changes JSONB;
BEGIN
  PERFORM assert_curator_or_service();
  SELECT * INTO a FROM curator_audit WHERE id = p_audit_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'This history entry no longer exists.'; END IF;
  v_entity := CASE a.entity_type WHEN 'ingredient_function' THEN 'function' WHEN 'ingredient_tag' THEN 'tag' ELSE a.entity_type END;
  IF a.action = 'undo' THEN RAISE EXCEPTION 'An undo cannot itself be undone. Make the change again instead.'; END IF;
  IF EXISTS (SELECT 1 FROM curator_audit WHERE undoes_id = a.id) THEN RAISE EXCEPTION 'This change has already been undone.'; END IF;
  IF a.action IN ('merge', 'merge_into') THEN
    RAISE EXCEPTION 'Merges cannot be undone. The survivor may have gained product lines, aliases or assignments since, and splitting them back would mean guessing. Fix the survivor by hand.';
  END IF;
  IF a.entity_type = 'ingredient' AND a.action = 'rename' AND coalesce((a.after->>'keep_previous_name')::BOOLEAN, false) THEN
    SELECT id INTO v_alias_audit_id FROM curator_audit
      WHERE entity_type = 'ingredient' AND entity_id = a.entity_id AND action = 'add_alias' AND created_at = a.created_at
        AND after->>'alias' = a.before->>'inci_name' AND after->>'language' = 'en'
        AND NOT EXISTS (SELECT 1 FROM curator_audit u WHERE u.undoes_id = curator_audit.id)
      ORDER BY seq DESC LIMIT 1;
  END IF;
  IF EXISTS (SELECT 1 FROM curator_audit n
    WHERE n.entity_type = a.entity_type AND n.entity_id = a.entity_id AND (n.created_at, n.seq) > (a.created_at, a.seq)
      AND n.action <> 'undo' AND n.id IS DISTINCT FROM v_alias_audit_id
      AND NOT EXISTS (SELECT 1 FROM curator_audit u WHERE u.undoes_id = n.id)) THEN
    RAISE EXCEPTION 'A later change to this % is in the way. Undo the newer change first.', v_entity;
  END IF;
  v_after := a.after;
  v_restore := a.before;

  IF a.entity_type = 'product' AND a.action IN ('unpublish', 'republish') THEN
    v_table := 'products'; v_columns := ARRAY['published', 'unpublished_reason', 'unpublished_at'];
  ELSIF a.entity_type = 'product' AND a.action = 'update_details' THEN
    v_table := 'products'; v_columns := ARRAY['name', 'brand_id', 'slug', 'short_description'];
    IF NOT EXISTS (SELECT 1 FROM brands WHERE id = (a.before->>'brand_id')::UUID AND NOT retired) THEN RAISE EXCEPTION 'The earlier brand has since been merged or retired.'; END IF;
    IF EXISTS (SELECT 1 FROM products WHERE id <> a.entity_id AND brand_id = (a.before->>'brand_id')::UUID AND lower(name) = lower(a.before->>'name')) THEN RAISE EXCEPTION 'Another product now has the earlier brand and name.'; END IF;
    IF EXISTS (SELECT 1 FROM products WHERE id <> a.entity_id AND slug = a.before->>'slug') THEN RAISE EXCEPTION 'Another product now uses the earlier URL slug.'; END IF;
  ELSIF a.entity_type = 'product' AND a.action = 'revise_ingredients' THEN
    IF NOT EXISTS (SELECT 1 FROM products WHERE id = a.entity_id) THEN RAISE EXCEPTION 'This product no longer exists.'; END IF;
    IF ARRAY(SELECT ingredient_id FROM product_ingredients WHERE product_id = a.entity_id ORDER BY position, id)
      IS DISTINCT FROM ARRAY(SELECT x::UUID FROM jsonb_array_elements_text(a.after->'ingredient_ids') WITH ORDINALITY e(x, o) ORDER BY o) THEN
      RAISE EXCEPTION 'A later change to this product is in the way: its formula differs from this entry.';
    END IF;
    v_ids := ARRAY(SELECT x::UUID FROM jsonb_array_elements_text(a.before->'ingredient_ids') WITH ORDINALITY e(x, o) ORDER BY o);
    IF coalesce(cardinality(v_ids), 0) = 0 THEN RAISE EXCEPTION 'The earlier formula was empty, and a product must keep at least one ingredient.'; END IF;
    IF EXISTS (SELECT 1 FROM unnest(v_ids) x WHERE NOT EXISTS (SELECT 1 FROM ingredients i WHERE i.id = x AND NOT i.retired)) THEN
      RAISE EXCEPTION 'An ingredient in the earlier formula has since been retired or merged.';
    END IF;
    IF EXISTS (SELECT 1 FROM product_ingredients WHERE product_id <> a.entity_id GROUP BY product_id HAVING array_agg(ingredient_id ORDER BY position) = v_ids) THEN
      RAISE EXCEPTION 'Another product already has the earlier formula.';
    END IF;
    RETURN jsonb_build_object('audit_id', a.id, 'changes', jsonb_build_array(jsonb_build_object('field', 'ingredient_ids', 'current', a.after->'ingredient_ids', 'restored', a.before->'ingredient_ids')));
  ELSIF a.entity_type = 'ingredient' AND a.action IN ('retire', 'restore') THEN
    v_table := 'ingredients'; v_columns := ARRAY['retired', 'retired_reason', 'retired_at'];
    IF NOT (a.before->>'retired')::BOOLEAN AND EXISTS (SELECT 1 FROM ingredients WHERE id = a.entity_id AND merged_into_id IS NOT NULL) THEN
      RAISE EXCEPTION 'Merged ingredients cannot be restored; use the survivor.';
    END IF;
  ELSIF a.entity_type = 'ingredient' AND a.action = 'update_information' THEN
    v_table := 'ingredient_information'; v_key := 'ingredient_id'; v_columns := ARRAY['rating', 'functions'];
    v_restore := jsonb_build_object('rating', NULL, 'functions', '[]'::JSONB) || a.before;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_restore->'functions') f WHERE NOT EXISTS (SELECT 1 FROM ingredient_function_catalog_entries c WHERE c.slug = f)) THEN
      RAISE EXCEPTION 'A function in the earlier version has since been renamed or merged.';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_restore->'functions') f JOIN ingredient_function_catalog_entries c ON c.slug = f WHERE c.retired AND NOT (a.after->'functions' ? f)) THEN
      RAISE EXCEPTION 'A function in the earlier version has since been retired.';
    END IF;
  ELSIF a.entity_type = 'ingredient' AND a.action = 'update_writeup' THEN
    v_table := 'ingredient_writeups'; v_key := 'ingredient_id'; v_columns := ARRAY['quick_facts', 'summary', 'details'];
    v_restore := jsonb_build_object('quick_facts', '[]'::JSONB, 'summary', NULL, 'details', NULL) || a.before;
  ELSIF a.entity_type = 'ingredient' AND a.action = 'rename' THEN
    v_table := 'ingredients'; v_columns := ARRAY['inci_name', 'slug'];
    IF EXISTS (SELECT 1 FROM ingredients WHERE id <> a.entity_id AND (inci_name = a.before->>'inci_name' OR normalized_name = inci_normalize(a.before->>'inci_name'))) THEN
      RAISE EXCEPTION 'Another ingredient now has the earlier INCI name.';
    END IF;
    IF EXISTS (SELECT 1 FROM ingredients WHERE id <> a.entity_id AND slug = a.before->>'slug') THEN RAISE EXCEPTION 'Another ingredient now uses the earlier slug.'; END IF;
  ELSIF a.entity_type = 'ingredient' AND a.action = 'add_alias' THEN
    IF NOT EXISTS (SELECT 1 FROM ingredient_aliases WHERE ingredient_id = a.entity_id AND alias = a.after->>'alias' AND language = a.after->>'language' AND alias_type::TEXT = a.after->>'alias_type') THEN
      RAISE EXCEPTION 'A later change to this ingredient is in the way: the alias is no longer present.';
    END IF;
    RETURN jsonb_build_object('audit_id', a.id, 'changes', jsonb_build_array(jsonb_build_object('field', 'alias', 'current', a.after, 'restored', NULL)));
  ELSIF a.entity_type = 'ingredient' AND a.action = 'remove_alias' THEN
    IF NOT EXISTS (SELECT 1 FROM ingredients WHERE id = a.entity_id) THEN RAISE EXCEPTION 'This ingredient no longer exists.'; END IF;
    IF EXISTS (SELECT 1 FROM ingredient_aliases WHERE ingredient_id = a.entity_id AND alias = a.before->>'alias' AND language = a.before->>'language') THEN
      RAISE EXCEPTION 'A later change to this ingredient is in the way: the alias is present again.';
    END IF;
    RETURN jsonb_build_object('audit_id', a.id, 'changes', jsonb_build_array(jsonb_build_object('field', 'alias', 'current', NULL, 'restored', a.before)));
  ELSIF a.entity_type = 'ingredient' AND a.action IN ('upsert_tag', 'publish_tag', 'review_tag', 'unpublish_tag', 'remove_tag') THEN
    IF NOT ingredient_tag_matches(a.entity_id, coalesce(a.after->>'tag', a.before->>'tag'), a.after) THEN
      RAISE EXCEPTION 'A later change to this ingredient is in the way: the % tag differs from this entry.', coalesce(a.after->>'tag', a.before->>'tag');
    END IF;
    RETURN jsonb_build_object('audit_id', a.id, 'changes', jsonb_build_array(jsonb_build_object('field', 'tag', 'current', nullif(a.after, '{}'), 'restored', nullif(a.before, '{}'))));
  ELSIF a.entity_type = 'ingredient_tag' AND a.action = 'update' THEN
    v_table := 'ingredient_tag_catalog'; v_columns := ARRAY['label', 'kind', 'description', 'good_for_skin_types', 'caution_for_skin_types', 'good_for_concerns',
      'caution_for_concerns', 'caution_if_sensitive', 'requires_citation', 'sort_order', 'active'];
  ELSIF a.entity_type = 'ingredient_function' AND a.action IN ('retire', 'restore') THEN
    v_table := 'ingredient_function_catalog_entries'; v_columns := ARRAY['retired', 'retired_reason', 'retired_at'];
    v_restore := a.before->'source'; v_after := a.after->'entry';
    IF NOT (v_restore->>'retired')::BOOLEAN AND EXISTS (SELECT 1 FROM ingredient_function_catalog_entries WHERE id = a.entity_id AND merged_into_slug IS NOT NULL) THEN
      RAISE EXCEPTION 'Merged functions cannot be restored.';
    END IF;
  ELSIF a.entity_type = 'ingredient_function' AND a.action = 'rename' THEN
    v_table := 'ingredient_function_catalog_entries'; v_columns := ARRAY['slug'];
    v_restore := a.before->'source'; v_after := a.after->'entry';
    IF EXISTS (SELECT 1 FROM ingredient_function_catalog_entries WHERE id <> a.entity_id AND slug = v_restore->>'slug') THEN
      RAISE EXCEPTION 'Another function now uses the earlier slug.';
    END IF;
  ELSIF a.entity_type = 'brand' AND a.action = 'update' THEN
    v_table := 'brands'; v_columns := ARRAY['name', 'slug'];
    IF EXISTS (SELECT 1 FROM brands WHERE id = a.entity_id AND retired) THEN RAISE EXCEPTION 'Merged brands cannot be edited.'; END IF;
    IF EXISTS (SELECT 1 FROM brands WHERE id <> a.entity_id AND upper(trim(name)) = upper(trim(a.before->>'name'))) THEN RAISE EXCEPTION 'Another brand now has the earlier name.'; END IF;
    IF EXISTS (SELECT 1 FROM brands WHERE id <> a.entity_id AND slug = a.before->>'slug') THEN RAISE EXCEPTION 'Another brand now uses the earlier slug.'; END IF;
  ELSE
    RAISE EXCEPTION 'This kind of change cannot be undone.';
  END IF;

  IF v_restore IS NULL OR v_after IS NULL OR NOT (v_restore ?& v_columns AND v_after ?& v_columns) THEN
    RAISE EXCEPTION 'This history entry is missing the fields needed to undo it.';
  END IF;
  v_match := curator_row_matches(v_table, v_key, a.entity_id, v_columns, v_after);
  IF v_match IS NULL THEN RAISE EXCEPTION 'This % no longer exists.', v_entity; END IF;
  IF NOT v_match THEN RAISE EXCEPTION 'A later change to this % is in the way: its current values differ from this entry.', v_entity; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('field', c, 'current', v_after->c, 'restored', v_restore->c) ORDER BY o), '[]') INTO v_changes
    FROM unnest(v_columns) WITH ORDINALITY u(c, o) WHERE v_after->c IS DISTINCT FROM v_restore->c;
  IF v_alias_audit_id IS NOT NULL AND EXISTS (SELECT 1 FROM ingredient_aliases WHERE ingredient_id = a.entity_id AND alias = a.before->>'inci_name' AND language = 'en') THEN
    v_changes := v_changes || jsonb_build_array(jsonb_build_object('field', 'alias', 'current', jsonb_build_object('alias', a.before->>'inci_name', 'language', 'en'), 'restored', NULL));
  ELSE
    v_alias_audit_id := NULL;
  END IF;
  RETURN jsonb_build_object('audit_id', a.id, 'changes', v_changes, 'table', v_table, 'key', v_key, 'columns', to_jsonb(v_columns), 'restore', v_restore, 'alias_audit_id', v_alias_audit_id);
END;
$$;

CREATE OR REPLACE FUNCTION undo_curator_change(p_audit_id UUID, p_actor TEXT, p_reason TEXT)
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  a curator_audit%ROWTYPE;
  v_reason TEXT;
  v_plan JSONB;
  v_normalized TEXT;
  v_id UUID;
BEGIN
  PERFORM assert_curator_or_service();
  v_reason := curator_reason(p_reason);
  IF nullif(trim(p_actor), '') IS NULL THEN RAISE EXCEPTION 'actor is required'; END IF;
  LOCK TABLE curator_audit, products, product_ingredients, ingredients, ingredient_information, ingredient_writeups, ingredient_aliases,
    ingredient_function_catalog_entries, ingredient_enrichment_queue, brands, brand_product_domains, ingredient_tags, ingredient_tag_catalog IN SHARE ROW EXCLUSIVE MODE;
  v_plan := curator_undo_plan(p_audit_id);
  SELECT * INTO a FROM curator_audit WHERE id = p_audit_id;
  IF a.action = 'revise_ingredients' THEN
    DELETE FROM product_ingredients WHERE product_id = a.entity_id;
    INSERT INTO product_ingredients(product_id, ingredient_id, position)
      SELECT a.entity_id, x::UUID, o::INTEGER FROM jsonb_array_elements_text(a.before->'ingredient_ids') WITH ORDINALITY e(x, o);
    UPDATE products SET updated_at = now() WHERE id = a.entity_id;
  ELSIF a.action = 'add_alias' THEN
    DELETE FROM ingredient_aliases WHERE ingredient_id = a.entity_id AND alias = a.after->>'alias' AND language = a.after->>'language';
  ELSIF a.action IN ('upsert_tag', 'publish_tag', 'review_tag', 'unpublish_tag', 'remove_tag') THEN
    PERFORM restore_ingredient_tag(a.entity_id, coalesce(a.after->>'tag', a.before->>'tag'), a.before);
  ELSIF a.action = 'remove_alias' THEN
    INSERT INTO ingredient_aliases(ingredient_id, alias, alias_type, language)
      VALUES (a.entity_id, a.before->>'alias', (a.before->>'alias_type')::alias_type, a.before->>'language');
  ELSE
    IF a.entity_type = 'brand' THEN SELECT normalized INTO v_normalized FROM brands WHERE id = a.entity_id; END IF;
    PERFORM curator_restore_row(v_plan->>'table', v_plan->>'key', a.entity_id, ARRAY(SELECT jsonb_array_elements_text(v_plan->'columns')), v_plan->'restore');
    IF a.entity_type = 'product' THEN UPDATE products SET updated_at = now() WHERE id = a.entity_id; END IF;
    IF a.entity_type = 'brand' THEN
      INSERT INTO brand_product_domains(normalized_brand_name, domain)
        SELECT (SELECT normalized FROM brands WHERE id = a.entity_id), domain FROM brand_product_domains WHERE normalized_brand_name = v_normalized
        ON CONFLICT DO NOTHING;
    END IF;
    IF a.entity_type = 'ingredient_function' AND a.action = 'rename' THEN
      PERFORM curator_rename_function_assignments(a.after#>>'{entry,slug}', a.before#>>'{source,slug}');
    END IF;
    IF v_plan->>'alias_audit_id' IS NOT NULL THEN
      DELETE FROM ingredient_aliases WHERE ingredient_id = a.entity_id AND alias = a.before->>'inci_name' AND language = 'en';
    END IF;
  END IF;
  INSERT INTO curator_audit(entity_type, entity_id, action, actor, before, after, reason, undoes_id)
    VALUES (a.entity_type, a.entity_id, 'undo', trim(p_actor),
      (SELECT coalesce(jsonb_object_agg(c->>'field', c->'current'), '{}') FROM jsonb_array_elements(v_plan->'changes') c),
      (SELECT coalesce(jsonb_object_agg(c->>'field', c->'restored'), '{}') FROM jsonb_array_elements(v_plan->'changes') c),
      v_reason, a.id)
    RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

DO $$
DECLARE f TEXT;
BEGIN
  FOREACH f IN ARRAY ARRAY[
    'upsert_ingredient_tag(UUID,TEXT,JSONB,TEXT)', 'publish_ingredient_tag(UUID,TEXT,TEXT)', 'unpublish_ingredient_tag(UUID,TEXT,TEXT)',
    'remove_ingredient_tag(UUID,TEXT,TEXT)',
    'save_ingredient_tag_catalog_entry(TEXT,TEXT,TEXT,TEXT,TEXT[],TEXT[],TEXT[],TEXT[],BOOLEAN,BOOLEAN,INTEGER,BOOLEAN,TEXT)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role, authenticated', f);
  END LOOP;
  FOREACH f IN ARRAY ARRAY[
    'ingredient_tag_snapshot(UUID,TEXT)', 'ingredient_tag_matches(UUID,TEXT,JSONB)', 'restore_ingredient_tag(UUID,TEXT,JSONB)',
    'audit_ingredient_tag(UUID,TEXT,TEXT,TEXT,JSONB)', 'lock_taggable_ingredient(UUID)', 'ingredient_tag_catalog_snapshot(TEXT)',
    'ingredient_tag_candidates(INTEGER,TEXT[])', 'ingredient_tag_review_candidates()', 'propose_ingredient_tags(TEXT,JSONB)',
    'publish_import_ingredient_tags(JSONB)',
    'mark_ingredient_tag_published(UUID,TEXT,TEXT,TEXT)', 'lock_ai_reviewable_tag(UUID,TEXT)',
    'ai_publish_ingredient_tag(UUID,TEXT)', 'ai_reject_ingredient_tag(UUID,TEXT)',
    'curator_undo_plan(UUID)', 'undo_curator_change(UUID,TEXT,TEXT)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f);
  END LOOP;
  REVOKE ALL ON FUNCTION ingredient_tag_source(JSONB) FROM PUBLIC, anon, authenticated;
  GRANT EXECUTE ON FUNCTION ingredient_tag_source(JSONB) TO service_role;
END;
$$;

NOTIFY pgrst, 'reload schema';
