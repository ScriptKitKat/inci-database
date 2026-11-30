CREATE TABLE IF NOT EXISTS public.ingredient_function_catalog_entries (
  slug TEXT PRIMARY KEY CHECK (length(slug) BETWEEN 1 AND 64 AND slug ~ '^[a-z][a-z0-9_]*$'
    AND slug !~ '_$|__')
);

INSERT INTO public.ingredient_function_catalog_entries (slug) VALUES
  ('humectant'),
  ('emollient'),
  ('occlusive'),
  ('skin_conditioning'),
  ('barrier_supporting'),
  ('soothing'),
  ('antioxidant'),
  ('exfoliating'),
  ('keratolytic'),
  ('anti_acne'),
  ('sebum_regulating'),
  ('antimicrobial'),
  ('skin_brightening'),
  ('pigmentation_regulating'),
  ('skin_renewal'),
  ('firming'),
  ('smoothing'),
  ('skin_protecting'),
  ('uv_filtering'),
  ('astringent'),
  ('absorbent_mattifying'),
  ('cooling'),
  ('warming'),
  ('deodorizing'),
  ('self_tanning'),
  ('solvent'),
  ('surfactant_cleansing'),
  ('emulsifier'),
  ('emulsion_stabilizer'),
  ('viscosity_controlling'),
  ('gelling'),
  ('film_forming'),
  ('preservative'),
  ('preservative_booster'),
  ('chelating'),
  ('ph_adjusting_buffering'),
  ('fragrance_perfuming'),
  ('colorant_opacifying'),
  ('abrasive'),
  ('anticaking'),
  ('anticorrosive'),
  ('antidandruff'),
  ('antifoaming'),
  ('antiplaque'),
  ('antiperspirant'),
  ('antistatic'),
  ('binding'),
  ('bleaching'),
  ('bulking'),
  ('denaturant'),
  ('depilatory'),
  ('detangling'),
  ('flavoring'),
  ('foam_boosting'),
  ('foaming'),
  ('hair_conditioning'),
  ('hair_dyeing'),
  ('hair_fixing'),
  ('hair_waving_or_straightening'),
  ('hydrotrope'),
  ('masking'),
  ('nail_conditioning'),
  ('oral_care'),
  ('oxidizing'),
  ('plasticizer'),
  ('propellant'),
  ('reducing'),
  ('refatting'),
  ('refreshing'),
  ('stabilizing'),
  ('surfactant'),
  ('tanning'),
  ('tonic'),
  ('uv_absorber')
ON CONFLICT DO NOTHING;

REVOKE ALL ON TABLE public.ingredient_function_catalog_entries FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.ingredient_function_catalog_entries TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.ingredient_function_catalog()
RETURNS TEXT[] LANGUAGE sql STABLE PARALLEL SAFE
AS $$ SELECT ARRAY(SELECT slug FROM public.ingredient_function_catalog_entries ORDER BY slug); $$;

CREATE OR REPLACE FUNCTION public.ingredient_functions_are_valid(function_values TEXT[])
RETURNS BOOLEAN LANGUAGE sql STABLE PARALLEL SAFE
AS $$ SELECT COALESCE(bool_and(value = ANY(public.ingredient_function_catalog())), true)
  FROM unnest(function_values) AS value; $$;

CREATE OR REPLACE FUNCTION public.add_ingredient_function(p_name TEXT)
RETURNS TEXT
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_slug TEXT;
BEGIN
  PERFORM assert_curator_or_service();
  v_slug := trim(BOTH '_' FROM regexp_replace(lower(trim(p_name)), '[[:space:]_-]+', '_', 'g'));
  IF v_slug IS NULL OR length(v_slug) NOT BETWEEN 1 AND 64
    OR v_slug !~ '^[a-z][a-z0-9_]*$' THEN
    RAISE EXCEPTION 'invalid ingredient function: use 1 to 64 letters, digits, or underscores, starting with a letter';
  END IF;
  INSERT INTO public.ingredient_function_catalog_entries (slug) VALUES (v_slug) ON CONFLICT DO NOTHING;
  RETURN v_slug;
END;
$$;

REVOKE ALL ON FUNCTION public.add_ingredient_function(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.add_ingredient_function(TEXT) TO service_role, authenticated;

NOTIFY pgrst, 'reload schema';
