DROP FUNCTION IF EXISTS search_ingredients(TEXT, INTEGER);

CREATE OR REPLACE FUNCTION search_ingredients(input TEXT, result_limit INTEGER DEFAULT 40)
RETURNS TABLE (
  id UUID,
  inci_name TEXT,
  confidence REAL,
  matched_alias TEXT,
  match_tier INTEGER
)
LANGUAGE plpgsql STABLE SET search_path = public, extensions
AS $$
DECLARE
  norm TEXT;
  effective_limit INTEGER;
BEGIN
  norm := inci_normalize(input);

  IF norm IS NULL OR length(norm) < 2 THEN
    RETURN;
  END IF;

  effective_limit := greatest(1, least(coalesce(result_limit, 40), 100));

  RETURN QUERY
  WITH name_matches AS (
    SELECT
      i.id AS ing_id,
      i.inci_name AS ing_name,
      NULL::TEXT AS alias_text,
      CASE
        WHEN regexp_replace(i.normalized_name, '\s+', '', 'g') = regexp_replace(norm, '\s+', '', 'g') THEN 1
        WHEN i.normalized_name LIKE norm || '%' THEN 3
        WHEN i.normalized_name ~ ('(^|\s)' || regexp_replace(norm, '([\.\[\]\(\)\{\}\^\$\*\+\?\|\\])', '\\\1', 'g')) THEN 5
        WHEN i.normalized_name LIKE '%' || norm || '%' THEN 7
        WHEN similarity(i.normalized_name, norm) > 0.3 THEN 8
        ELSE NULL
      END AS tier,
      similarity(i.normalized_name, norm) AS sim,
      length(i.inci_name) AS name_len
    FROM ingredients i
    WHERE NOT i.retired
      AND (
        i.normalized_name LIKE '%' || norm || '%'
        OR similarity(i.normalized_name, norm) > 0.3
      )
  ),
  alias_matches AS (
    SELECT
      i.id AS ing_id,
      i.inci_name AS ing_name,
      a.alias AS alias_text,
      CASE
        WHEN regexp_replace(a.normalized_alias, '\s+', '', 'g') = regexp_replace(norm, '\s+', '', 'g') THEN 2
        WHEN a.normalized_alias LIKE norm || '%' THEN 4
        WHEN a.normalized_alias ~ ('(^|\s)' || regexp_replace(norm, '([\.\[\]\(\)\{\}\^\$\*\+\?\|\\])', '\\\1', 'g')) THEN 6
        WHEN a.normalized_alias LIKE '%' || norm || '%' THEN 7
        WHEN similarity(a.normalized_alias, norm) > 0.3 THEN 8
        ELSE NULL
      END AS tier,
      similarity(a.normalized_alias, norm) AS sim,
      length(i.inci_name) AS name_len
    FROM ingredient_aliases a
    JOIN ingredients i ON i.id = a.ingredient_id
    WHERE NOT i.retired
      AND (
        a.normalized_alias LIKE '%' || norm || '%'
        OR similarity(a.normalized_alias, norm) > 0.3
      )
  ),
  combined AS (
    SELECT * FROM name_matches WHERE tier IS NOT NULL
    UNION ALL
    SELECT * FROM alias_matches WHERE tier IS NOT NULL
  ),
  ranked AS (
    SELECT DISTINCT ON (ing_id)
      ing_id,
      ing_name,
      alias_text,
      tier,
      sim,
      name_len
    FROM combined
    ORDER BY ing_id, tier, sim DESC, name_len, alias_text NULLS FIRST
  )
  SELECT
    r.ing_id,
    r.ing_name,
    r.sim,
    r.alias_text,
    r.tier
  FROM ranked r
  ORDER BY r.tier, r.sim DESC, r.name_len, r.ing_name
  LIMIT effective_limit;
END;
$$;

CREATE INDEX IF NOT EXISTS aliases_normalized_prefix ON ingredient_aliases (normalized_alias text_pattern_ops);

REVOKE EXECUTE ON FUNCTION search_ingredients(TEXT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION search_ingredients(TEXT, INTEGER) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION match_ingredient(input TEXT)
RETURNS TABLE (ingredient_id UUID, match_type TEXT, confidence REAL)
LANGUAGE plpgsql STABLE SET search_path = public, extensions AS $$
DECLARE
  norm TEXT := inci_normalize(input);
BEGIN
  RETURN QUERY
    SELECT i.id, 'canonical_exact'::TEXT, 1.0::REAL
    FROM ingredients i
    WHERE NOT i.retired AND i.normalized_name = norm
    LIMIT 1;
  IF FOUND THEN RETURN; END IF;

  RETURN QUERY
    SELECT a.ingredient_id, 'alias_exact'::TEXT, 0.98::REAL
    FROM ingredient_aliases a
    JOIN ingredients i ON i.id = a.ingredient_id
    WHERE NOT i.retired AND a.normalized_alias = norm
    ORDER BY (i.normalized_name = norm) DESC, i.inci_name, a.alias
    LIMIT 1;
  IF FOUND THEN RETURN; END IF;

  RETURN QUERY
    SELECT m.ing_id, m.match_type, m.sim
    FROM (
      SELECT i.id           AS ing_id,
             'canonical_fuzzy'::TEXT AS match_type,
             similarity(i.normalized_name, norm) AS sim
      FROM ingredients i
      WHERE NOT i.retired AND similarity(i.normalized_name, norm) > 0.3
      UNION ALL
      SELECT a.ingredient_id AS ing_id,
             'alias_fuzzy'::TEXT AS match_type,
             similarity(a.normalized_alias, norm) AS sim
      FROM ingredient_aliases a JOIN ingredients i ON i.id = a.ingredient_id
      WHERE NOT i.retired AND similarity(a.normalized_alias, norm) > 0.3
    ) m
    ORDER BY m.sim DESC
    LIMIT 1;
END;
$$;

DO $$
DECLARE
  v_water_id UUID;
  v_rice_id UUID;
  v_water_aliases TEXT[] := ARRAY['water', 'aqua', 'eau', 'purified water', 'distilled water'];
  v_alias TEXT;
BEGIN
  SELECT id INTO v_water_id FROM ingredients WHERE inci_normalize(inci_name) = inci_normalize('Water');
  SELECT id INTO v_rice_id FROM ingredients WHERE inci_normalize(inci_name) = inci_normalize('ORYZA SATIVA LEES WATER');

  IF v_water_id IS NULL OR v_rice_id IS NULL THEN
    RETURN;
  END IF;

  FOR v_alias IN
    SELECT a.alias FROM ingredient_aliases a
    WHERE a.ingredient_id = v_rice_id
      AND inci_normalize(a.alias) = ANY (SELECT inci_normalize(unnest) FROM unnest(v_water_aliases))
  LOOP
    IF NOT EXISTS (
      SELECT 1 FROM ingredient_aliases
      WHERE ingredient_id = v_water_id AND inci_normalize(alias) = inci_normalize(v_alias)
    ) THEN
      INSERT INTO ingredient_aliases (ingredient_id, alias, alias_type, language, source)
      VALUES (v_water_id, v_alias, 'synonym', 'en', 'manual')
      ON CONFLICT (ingredient_id, alias, language) DO NOTHING;
    END IF;
  END LOOP;

  DELETE FROM ingredient_aliases
  WHERE ingredient_id = v_rice_id
    AND inci_normalize(alias) = ANY (SELECT inci_normalize(unnest) FROM unnest(v_water_aliases));
END;
$$;

NOTIFY pgrst, 'reload schema';
