CREATE FUNCTION public.seed_fda_cosmetic_colorants() RETURNS void
LANGUAGE plpgsql SET search_path = public, pg_temp AS $seed$
DECLARE c record; a record; v_target uuid; v_other uuid; v_source uuid; v_root uuid; v_next uuid; v_ref text; v_target_ref text; v_cosing_source uuid; v_function text; v_function_id uuid;
BEGIN
  LOCK TABLE ingredients IN SHARE ROW EXCLUSIVE MODE;
  FOR c IN SELECT * FROM (VALUES
    ('CI 42090', '32756', '2650-18-2/ 37307-56-5/ 3844-45-9', '-/ -/ 223-339-8', ARRAY['COLORANT', 'HAIR DYEING']::text[]),
    ('CI 73015', '32793', '860-22-0', '212-728-8', ARRAY['COLORANT']::text[]),
    ('CI 42053', '32754', '2353-45-9', '219-091-5', ARRAY['COLORANT']::text[]),
    ('CI 45430', '32774', '16423-68-0 / 12227-78-0', '240-474-8 / 235-440-4', ARRAY['COLORANT']::text[]),
    ('CI 14700', '32711', '4548-53-2', '224-909-9', ARRAY['COLORANT']::text[]),
    ('CI 16035', '32725', '25956-17-6', '247-368-0', ARRAY['COLORANT', 'HAIR DYEING']::text[]),
    ('CI 19140', '32737', '1934-21-0', '217-699-5', ARRAY['COLORANT', 'HAIR DYEING']::text[]),
    ('CI 15985', '32724', '2783-94-0', '220-491-7', ARRAY['COLORANT']::text[]),
    ('CI 77266', '98573', '1333-86-4; 7440-44-0', '215-609-9; 231-153-3; 931-328-0; 931-334-3', ARRAY['COLORANT']::text[]),
    ('CI 77267', '32821', '8021-99-6', '232-421-2', ARRAY['COLORANT']::text[]),
    ('CI 20170', '84483', '1320-07-6 / 6371-84-2', '215-296-9 / -', ARRAY['COLORANT', 'HAIR DYEING']::text[]),
    ('CI 61570', '32786', '4403-90-1', '224-546-6', ARRAY['COLORANT']::text[]),
    ('CI 61565', '32785', '128-80-3', '204-909-5', ARRAY['COLORANT']::text[]),
    ('CI 59040', '32781', '6358-69-6', '228-783-6', ARRAY['COLORANT']::text[]),
    ('CI 15510', '32714', '633-96-5', '211-199-0', ARRAY['COLORANT']::text[]),
    ('CI 45370', '32768', '4372-02-5 / 596-03-2', '224-468-2 / 209-876-0', ARRAY['COLORANT']::text[]),
    ('CI 45425', '32773', '33239-19-9', '251-419-2', ARRAY['COLORANT']::text[]),
    ('CI 15850', '32720', '5858-81-1', '227-497-9', ARRAY['COLORANT', 'HAIR DYEING']::text[]),
    ('CI 26100', '32744', '85-86-9', '201-638-4', ARRAY['COLORANT']::text[]),
    ('CI 45380', '32769', '17372-87-1 / 548-26-5 / 15876-39-8 / 15086-94-9 / 94021-89-3', '241-409-6 / - / 240-005-7 / 239-138-3 / 301-481-2', ARRAY['COLORANT']::text[]),
    ('CI 45410', '32772', '18472-87-2 / 13473-26-2', '242-355-6 / 236-747-6', ARRAY['COLORANT', 'HAIR DYEING']::text[]),
    ('CI 73360', '32794', '2379-74-0', '219-163-6', ARRAY['COLORANT']::text[]),
    ('CI 15800', '32719', '6371-76-2', '228-899-7', ARRAY['COLORANT']::text[]),
    ('CI 17200', '32730', '3567-66-6', '222-656-9', ARRAY['COLORANT', 'HAIR DYEING']::text[]),
    ('CI 15880', '32722', '6417-83-0', '229-142-3', ARRAY['COLORANT']::text[]),
    ('CI 12085', '32702', '2814-77-9', '220-562-2', ARRAY['COLORANT']::text[]),
    ('CI 60725', '32783', '81-48-1', '201-353-5', ARRAY['COLORANT']::text[]),
    ('CI 45350', '32767', '518-47-8 / 2321-07-5 / 6417-85-2', '208-253-0 / 219-031-8 / 229-143-9', ARRAY['COLORANT']::text[]),
    ('CI 47005', '32776', '8004-92-0 / 94891-32-4 / 95193-83-2 / 68814-04-0', '- / 305-632-3 / 305-897-5', ARRAY['COLORANT']::text[]),
    ('CI 47000', '32775', '8003-22-3', '232-318-2', ARRAY['COLORANT', 'HAIR DYEING']::text[]),
    ('CI 60730', '32784', '4430-18-6', '224-618-7', ARRAY['COLORANT']::text[]),
    ('CI 10316', '32696', '846-70-8', '212-690-2', ARRAY['COLORANT', 'HAIR DYEING']::text[])
  ) AS v(inci_name, cosing_ref_no, cas_no, ec_no, function_names) LOOP
    v_target := NULL;
    SELECT id INTO v_target FROM ingredients
      WHERE merged_into_id IS NULL AND inci_normalize(inci_name) = inci_normalize(c.inci_name)
      ORDER BY (btrim(cosing_ref_no) = c.cosing_ref_no) DESC NULLS LAST, created_at, id LIMIT 1;
    IF v_target IS NULL THEN
      SELECT id INTO v_target FROM ingredients
        WHERE merged_into_id IS NULL AND btrim(cosing_ref_no) = c.cosing_ref_no LIMIT 1;
    END IF;
    IF v_target IS NULL THEN
      SELECT id INTO v_other FROM ingredients
        WHERE merged_into_id IS NOT NULL AND inci_normalize(inci_name) = inci_normalize(c.inci_name)
        ORDER BY created_at, id LIMIT 1;
      IF v_other IS NOT NULL THEN
        v_root := v_other;
        LOOP
          SELECT merged_into_id INTO v_next FROM ingredients WHERE id = v_root;
          EXIT WHEN v_next IS NULL;
          v_root := v_next;
        END LOOP;
        v_target := v_root;
      END IF;
    END IF;
    IF v_target IS NULL THEN
      INSERT INTO ingredients(inci_name, cosing_ref_no, cas_no, ec_no)
        VALUES (c.inci_name, c.cosing_ref_no, c.cas_no, c.ec_no) RETURNING id INTO v_target;
    END IF;
    FOR v_other IN SELECT id FROM ingredients
      WHERE merged_into_id IS NULL AND id <> v_target
        AND (inci_normalize(inci_name) = inci_normalize(c.inci_name) OR btrim(cosing_ref_no) = c.cosing_ref_no)
      ORDER BY created_at, id LOOP
      v_source := v_other;
      PERFORM 1 FROM ingredients WHERE id IN (v_source, v_target) ORDER BY id FOR UPDATE;
      DELETE FROM ingredient_interactions WHERE (ingredient_a_id = v_source AND ingredient_b_id = v_target) OR (ingredient_a_id = v_target AND ingredient_b_id = v_source);
      DELETE FROM ingredient_interactions s WHERE v_source IN (s.ingredient_a_id, s.ingredient_b_id) AND EXISTS (
        SELECT 1 FROM ingredient_interactions t WHERE t.ingredient_a_id = least(v_target, CASE WHEN s.ingredient_a_id = v_source THEN s.ingredient_b_id ELSE s.ingredient_a_id END)
          AND t.ingredient_b_id = greatest(v_target, CASE WHEN s.ingredient_a_id = v_source THEN s.ingredient_b_id ELSE s.ingredient_a_id END));
      UPDATE ingredient_interactions SET ingredient_a_id = least(v_target, CASE WHEN ingredient_a_id = v_source THEN ingredient_b_id ELSE ingredient_a_id END),
        ingredient_b_id = greatest(v_target, CASE WHEN ingredient_a_id = v_source THEN ingredient_b_id ELSE ingredient_a_id END) WHERE v_source IN (ingredient_a_id, ingredient_b_id);
      UPDATE product_ingredients SET ingredient_id = v_target WHERE ingredient_id = v_source;
      UPDATE submission_tokens SET ingredient_id = v_target WHERE ingredient_id = v_source;
      UPDATE submission_tokens SET suggested_ingredient_id = v_target WHERE suggested_ingredient_id = v_source;
      INSERT INTO ingredient_aliases(ingredient_id, alias, alias_normalized)
        SELECT v_target, alias, alias_normalized FROM ingredient_aliases WHERE ingredient_id = v_source ON CONFLICT DO NOTHING;
      DELETE FROM ingredient_aliases WHERE ingredient_id = v_source;
      INSERT INTO ingredient_aliases(ingredient_id, alias, alias_normalized)
        SELECT v_target, inci_name, inci_normalize(inci_name) FROM ingredients WHERE id = v_source ON CONFLICT DO NOTHING;
      UPDATE ingredients SET merged_into_id = v_target WHERE id = v_source;
      UPDATE ingredients SET merged_into_id = v_target WHERE merged_into_id = v_source;
    END LOOP;
    INSERT INTO sources(url) VALUES ('https://ec.europa.eu/growth/tools-databases/cosing/details/' || c.cosing_ref_no)
      ON CONFLICT (url) DO UPDATE SET url = excluded.url RETURNING id INTO v_cosing_source;
    INSERT INTO ingredient_sources(ingredient_id, source_id, supports) VALUES (v_target, v_cosing_source, 'existence') ON CONFLICT DO NOTHING;
    SELECT nullif(btrim(cosing_ref_no), '') INTO v_target_ref FROM ingredients WHERE id = v_target;
    v_ref := v_target_ref;
    IF v_ref IS NULL THEN
      SELECT btrim(m.cosing_ref_no) INTO v_ref FROM ingredients m
        WHERE m.merged_into_id = v_target AND btrim(m.cosing_ref_no) = c.cosing_ref_no LIMIT 1;
      IF v_ref IS NULL THEN v_ref := c.cosing_ref_no; END IF;
    END IF;
    UPDATE ingredients SET cosing_ref_no = v_ref,
      cas_no = coalesce(nullif(btrim(cas_no), ''), c.cas_no),
      ec_no = coalesce(nullif(btrim(ec_no), ''), c.ec_no),
      verified_at = coalesce(verified_at, now())
      WHERE id = v_target;
    FOREACH v_function IN ARRAY c.function_names LOOP
      SELECT id INTO v_function_id FROM functions WHERE lower(label) = lower(v_function) OR code = lower(regexp_replace(v_function, '[^a-zA-Z0-9]+', '_', 'g')) ORDER BY id LIMIT 1;
      IF NOT FOUND THEN
        INSERT INTO functions(code, label) VALUES (lower(regexp_replace(v_function, '[^a-zA-Z0-9]+', '_', 'g')), v_function)
          ON CONFLICT (code) DO UPDATE SET code = excluded.code RETURNING id INTO v_function_id;
      END IF;
      INSERT INTO ingredient_functions(ingredient_id, function_id, source_id) VALUES (v_target, v_function_id, v_cosing_source) ON CONFLICT DO NOTHING;
    END LOOP;
    FOR a IN SELECT * FROM (VALUES
      ('CI 42090', 'CI42090'),
      ('CI 42090', 'Blue 1'),
      ('CI 42090', 'Blue No. 1'),
      ('CI 42090', 'FD&C Blue 1'),
      ('CI 42090', 'FD&C Blue No. 1'),
      ('CI 42090', 'FD & C Blue 1'),
      ('CI 42090', 'FD & C Blue No. 1'),
      ('CI 42090', 'Blue 4'),
      ('CI 42090', 'Blue No. 4'),
      ('CI 42090', 'D&C Blue 4'),
      ('CI 42090', 'D&C Blue No. 4'),
      ('CI 42090', 'D & C Blue 4'),
      ('CI 42090', 'D & C Blue No. 4'),
      ('CI 42090', 'Blue 1 Lake'),
      ('CI 42090', 'Blue 1 Aluminum Lake'),
      ('CI 42090', 'FD&C Blue No. 1 Lake'),
      ('CI 42090', 'FD&C Blue No. 1 Aluminum Lake'),
      ('CI 42090', 'D&C Blue No. 4 Lake'),
      ('CI 73015', 'CI73015'),
      ('CI 73015', 'Blue 2'),
      ('CI 73015', 'Blue No. 2'),
      ('CI 73015', 'FD&C Blue 2'),
      ('CI 73015', 'FD&C Blue No. 2'),
      ('CI 73015', 'FD & C Blue 2'),
      ('CI 73015', 'FD & C Blue No. 2'),
      ('CI 73015', 'Blue 2 Lake'),
      ('CI 73015', 'FD&C Blue No. 2 Aluminum Lake'),
      ('CI 42053', 'CI42053'),
      ('CI 42053', 'Green 3'),
      ('CI 42053', 'Green No. 3'),
      ('CI 42053', 'FD&C Green 3'),
      ('CI 42053', 'FD&C Green No. 3'),
      ('CI 42053', 'FD & C Green 3'),
      ('CI 42053', 'FD & C Green No. 3'),
      ('CI 45430', 'CI45430'),
      ('CI 45430', 'Red 3'),
      ('CI 45430', 'Red No. 3'),
      ('CI 45430', 'FD&C Red 3'),
      ('CI 45430', 'FD&C Red No. 3'),
      ('CI 45430', 'FD & C Red 3'),
      ('CI 45430', 'FD & C Red No. 3'),
      ('CI 45430', 'Red 3 Lake'),
      ('CI 45430', 'FD&C Red No. 3 Aluminum Lake'),
      ('CI 14700', 'CI14700'),
      ('CI 14700', 'Red 4'),
      ('CI 14700', 'Red No. 4'),
      ('CI 14700', 'FD&C Red 4'),
      ('CI 14700', 'FD&C Red No. 4'),
      ('CI 14700', 'FD & C Red 4'),
      ('CI 14700', 'FD & C Red No. 4'),
      ('CI 16035', 'CI16035'),
      ('CI 16035', 'Red 40'),
      ('CI 16035', 'Red No. 40'),
      ('CI 16035', 'FD&C Red 40'),
      ('CI 16035', 'FD&C Red No. 40'),
      ('CI 16035', 'FD & C Red 40'),
      ('CI 16035', 'FD & C Red No. 40'),
      ('CI 16035', 'Red 40 Lake'),
      ('CI 16035', 'Red 40 Aluminum Lake'),
      ('CI 16035', 'FD&C Red No. 40 Lake'),
      ('CI 16035', 'FD&C Red No. 40 Aluminum Lake'),
      ('CI 19140', 'CI19140'),
      ('CI 19140', 'Yellow 5'),
      ('CI 19140', 'Yellow No. 5'),
      ('CI 19140', 'FD&C Yellow 5'),
      ('CI 19140', 'FD&C Yellow No. 5'),
      ('CI 19140', 'FD & C Yellow 5'),
      ('CI 19140', 'FD & C Yellow No. 5'),
      ('CI 19140', 'Yellow 5 Lake'),
      ('CI 19140', 'Yellow 5 Aluminum Lake'),
      ('CI 19140', 'FD&C Yellow No. 5 Lake'),
      ('CI 19140', 'FD&C Yellow No. 5 Aluminum Lake'),
      ('CI 15985', 'CI15985'),
      ('CI 15985', 'Yellow 6'),
      ('CI 15985', 'Yellow No. 6'),
      ('CI 15985', 'FD&C Yellow 6'),
      ('CI 15985', 'FD&C Yellow No. 6'),
      ('CI 15985', 'FD & C Yellow 6'),
      ('CI 15985', 'FD & C Yellow No. 6'),
      ('CI 15985', 'Yellow 6 Lake'),
      ('CI 15985', 'Yellow 6 Aluminum Lake'),
      ('CI 15985', 'FD&C Yellow No. 6 Lake'),
      ('CI 15985', 'FD&C Yellow No. 6 Aluminum Lake'),
      ('CI 77266', 'CI77266'),
      ('CI 77266', 'Black 2'),
      ('CI 77266', 'Black No. 2'),
      ('CI 77266', 'D&C Black 2'),
      ('CI 77266', 'D&C Black No. 2'),
      ('CI 77266', 'D & C Black 2'),
      ('CI 77266', 'D & C Black No. 2'),
      ('CI 77267', 'CI77267'),
      ('CI 77267', 'Black 3'),
      ('CI 77267', 'Black No. 3'),
      ('CI 77267', 'D&C Black 3'),
      ('CI 77267', 'D&C Black No. 3'),
      ('CI 77267', 'D & C Black 3'),
      ('CI 77267', 'D & C Black No. 3'),
      ('CI 20170', 'CI20170'),
      ('CI 20170', 'Brown 1'),
      ('CI 20170', 'Brown No. 1'),
      ('CI 20170', 'D&C Brown 1'),
      ('CI 20170', 'D&C Brown No. 1'),
      ('CI 20170', 'D & C Brown 1'),
      ('CI 20170', 'D & C Brown No. 1'),
      ('CI 61570', 'CI61570'),
      ('CI 61570', 'Green 5'),
      ('CI 61570', 'Green No. 5'),
      ('CI 61570', 'D&C Green 5'),
      ('CI 61570', 'D&C Green No. 5'),
      ('CI 61570', 'D & C Green 5'),
      ('CI 61570', 'D & C Green No. 5'),
      ('CI 61565', 'CI61565'),
      ('CI 61565', 'Green 6'),
      ('CI 61565', 'Green No. 6'),
      ('CI 61565', 'D&C Green 6'),
      ('CI 61565', 'D&C Green No. 6'),
      ('CI 61565', 'D & C Green 6'),
      ('CI 61565', 'D & C Green No. 6'),
      ('CI 59040', 'CI59040'),
      ('CI 59040', 'Green 8'),
      ('CI 59040', 'Green No. 8'),
      ('CI 59040', 'D&C Green 8'),
      ('CI 59040', 'D&C Green No. 8'),
      ('CI 59040', 'D & C Green 8'),
      ('CI 59040', 'D & C Green No. 8'),
      ('CI 15510', 'CI15510'),
      ('CI 15510', 'Orange 4'),
      ('CI 15510', 'Orange No. 4'),
      ('CI 15510', 'D&C Orange 4'),
      ('CI 15510', 'D&C Orange No. 4'),
      ('CI 15510', 'D & C Orange 4'),
      ('CI 15510', 'D & C Orange No. 4'),
      ('CI 45370', 'CI45370'),
      ('CI 45370', 'Orange 5'),
      ('CI 45370', 'Orange No. 5'),
      ('CI 45370', 'D&C Orange 5'),
      ('CI 45370', 'D&C Orange No. 5'),
      ('CI 45370', 'D & C Orange 5'),
      ('CI 45370', 'D & C Orange No. 5'),
      ('CI 45370', 'Orange 5 Lake'),
      ('CI 45370', 'D&C Orange No. 5 Lake'),
      ('CI 45425', 'CI45425'),
      ('CI 45425', 'Orange 10'),
      ('CI 45425', 'Orange No. 10'),
      ('CI 45425', 'D&C Orange 10'),
      ('CI 45425', 'D&C Orange No. 10'),
      ('CI 45425', 'D & C Orange 10'),
      ('CI 45425', 'D & C Orange No. 10'),
      ('CI 45425', 'Orange 11'),
      ('CI 45425', 'Orange No. 11'),
      ('CI 45425', 'D&C Orange 11'),
      ('CI 45425', 'D&C Orange No. 11'),
      ('CI 45425', 'D & C Orange 11'),
      ('CI 45425', 'D & C Orange No. 11'),
      ('CI 45425', 'Orange 10 Lake'),
      ('CI 45425', 'D&C Orange No. 10 Lake'),
      ('CI 15850', 'CI15850'),
      ('CI 15850', 'Red 6'),
      ('CI 15850', 'Red No. 6'),
      ('CI 15850', 'D&C Red 6'),
      ('CI 15850', 'D&C Red No. 6'),
      ('CI 15850', 'D & C Red 6'),
      ('CI 15850', 'D & C Red No. 6'),
      ('CI 15850', 'Red 7'),
      ('CI 15850', 'Red No. 7'),
      ('CI 15850', 'D&C Red 7'),
      ('CI 15850', 'D&C Red No. 7'),
      ('CI 15850', 'D & C Red 7'),
      ('CI 15850', 'D & C Red No. 7'),
      ('CI 15850', 'Red 6 Lake'),
      ('CI 15850', 'Red 7 Lake'),
      ('CI 15850', 'D&C Red No. 6 Lake'),
      ('CI 15850', 'D&C Red No. 7 Lake'),
      ('CI 15850', 'D&C Red No. 7 Calcium Lake'),
      ('CI 26100', 'CI26100'),
      ('CI 26100', 'Red 17'),
      ('CI 26100', 'Red No. 17'),
      ('CI 26100', 'D&C Red 17'),
      ('CI 26100', 'D&C Red No. 17'),
      ('CI 26100', 'D & C Red 17'),
      ('CI 26100', 'D & C Red No. 17'),
      ('CI 45380', 'CI45380'),
      ('CI 45380', 'Red 21'),
      ('CI 45380', 'Red No. 21'),
      ('CI 45380', 'D&C Red 21'),
      ('CI 45380', 'D&C Red No. 21'),
      ('CI 45380', 'D & C Red 21'),
      ('CI 45380', 'D & C Red No. 21'),
      ('CI 45380', 'Red 22'),
      ('CI 45380', 'Red No. 22'),
      ('CI 45380', 'D&C Red 22'),
      ('CI 45380', 'D&C Red No. 22'),
      ('CI 45380', 'D & C Red 22'),
      ('CI 45380', 'D & C Red No. 22'),
      ('CI 45380', 'Red 21 Lake'),
      ('CI 45380', 'Red 22 Lake'),
      ('CI 45380', 'D&C Red No. 21 Lake'),
      ('CI 45380', 'D&C Red No. 22 Lake'),
      ('CI 45410', 'CI45410'),
      ('CI 45410', 'Red 27'),
      ('CI 45410', 'Red No. 27'),
      ('CI 45410', 'D&C Red 27'),
      ('CI 45410', 'D&C Red No. 27'),
      ('CI 45410', 'D & C Red 27'),
      ('CI 45410', 'D & C Red No. 27'),
      ('CI 45410', 'Red 28'),
      ('CI 45410', 'Red No. 28'),
      ('CI 45410', 'D&C Red 28'),
      ('CI 45410', 'D&C Red No. 28'),
      ('CI 45410', 'D & C Red 28'),
      ('CI 45410', 'D & C Red No. 28'),
      ('CI 45410', 'Red 27 Lake'),
      ('CI 45410', 'Red 28 Lake'),
      ('CI 45410', 'Red 27 Aluminum Lake'),
      ('CI 45410', 'Red 28 Aluminum Lake'),
      ('CI 45410', 'D&C Red No. 27 Lake'),
      ('CI 45410', 'D&C Red No. 28 Lake'),
      ('CI 45410', 'D&C Red No. 27 Aluminum Lake'),
      ('CI 45410', 'D&C Red No. 28 Aluminum Lake'),
      ('CI 73360', 'CI73360'),
      ('CI 73360', 'Red 30'),
      ('CI 73360', 'Red No. 30'),
      ('CI 73360', 'D&C Red 30'),
      ('CI 73360', 'D&C Red No. 30'),
      ('CI 73360', 'D & C Red 30'),
      ('CI 73360', 'D & C Red No. 30'),
      ('CI 73360', 'Red 30 Lake'),
      ('CI 73360', 'D&C Red No. 30 Lake'),
      ('CI 15800', 'CI15800'),
      ('CI 15800', 'Red 31'),
      ('CI 15800', 'Red No. 31'),
      ('CI 15800', 'D&C Red 31'),
      ('CI 15800', 'D&C Red No. 31'),
      ('CI 15800', 'D & C Red 31'),
      ('CI 15800', 'D & C Red No. 31'),
      ('CI 17200', 'CI17200'),
      ('CI 17200', 'Red 33'),
      ('CI 17200', 'Red No. 33'),
      ('CI 17200', 'D&C Red 33'),
      ('CI 17200', 'D&C Red No. 33'),
      ('CI 17200', 'D & C Red 33'),
      ('CI 17200', 'D & C Red No. 33'),
      ('CI 17200', 'Red 33 Lake'),
      ('CI 17200', 'D&C Red No. 33 Lake'),
      ('CI 15880', 'CI15880'),
      ('CI 15880', 'Red 34'),
      ('CI 15880', 'Red No. 34'),
      ('CI 15880', 'D&C Red 34'),
      ('CI 15880', 'D&C Red No. 34'),
      ('CI 15880', 'D & C Red 34'),
      ('CI 15880', 'D & C Red No. 34'),
      ('CI 12085', 'CI12085'),
      ('CI 12085', 'Red 36'),
      ('CI 12085', 'Red No. 36'),
      ('CI 12085', 'D&C Red 36'),
      ('CI 12085', 'D&C Red No. 36'),
      ('CI 12085', 'D & C Red 36'),
      ('CI 12085', 'D & C Red No. 36'),
      ('CI 60725', 'CI60725'),
      ('CI 60725', 'Violet 2'),
      ('CI 60725', 'Violet No. 2'),
      ('CI 60725', 'D&C Violet 2'),
      ('CI 60725', 'D&C Violet No. 2'),
      ('CI 60725', 'D & C Violet 2'),
      ('CI 60725', 'D & C Violet No. 2'),
      ('CI 45350', 'CI45350'),
      ('CI 45350', 'Yellow 7'),
      ('CI 45350', 'Yellow No. 7'),
      ('CI 45350', 'D&C Yellow 7'),
      ('CI 45350', 'D&C Yellow No. 7'),
      ('CI 45350', 'D & C Yellow 7'),
      ('CI 45350', 'D & C Yellow No. 7'),
      ('CI 45350', 'Yellow 8'),
      ('CI 45350', 'Yellow No. 8'),
      ('CI 45350', 'D&C Yellow 8'),
      ('CI 45350', 'D&C Yellow No. 8'),
      ('CI 45350', 'D & C Yellow 8'),
      ('CI 45350', 'D & C Yellow No. 8'),
      ('CI 47005', 'CI47005'),
      ('CI 47005', 'Yellow 10'),
      ('CI 47005', 'Yellow No. 10'),
      ('CI 47005', 'D&C Yellow 10'),
      ('CI 47005', 'D&C Yellow No. 10'),
      ('CI 47005', 'D & C Yellow 10'),
      ('CI 47005', 'D & C Yellow No. 10'),
      ('CI 47005', 'Yellow 10 Lake'),
      ('CI 47005', 'D&C Yellow No. 10 Lake'),
      ('CI 47000', 'CI47000'),
      ('CI 47000', 'Yellow 11'),
      ('CI 47000', 'Yellow No. 11'),
      ('CI 47000', 'D&C Yellow 11'),
      ('CI 47000', 'D&C Yellow No. 11'),
      ('CI 47000', 'D & C Yellow 11'),
      ('CI 47000', 'D & C Yellow No. 11'),
      ('CI 60730', 'CI60730'),
      ('CI 60730', 'Ext. Violet 2'),
      ('CI 60730', 'Ext. Violet No. 2'),
      ('CI 60730', 'Ext. D&C Violet 2'),
      ('CI 60730', 'Ext. D&C Violet No. 2'),
      ('CI 60730', 'Ext. D & C Violet 2'),
      ('CI 60730', 'Ext. D & C Violet No. 2'),
      ('CI 10316', 'CI10316'),
      ('CI 10316', 'Ext. Yellow 7'),
      ('CI 10316', 'Ext. Yellow No. 7'),
      ('CI 10316', 'Ext. D&C Yellow 7'),
      ('CI 10316', 'Ext. D&C Yellow No. 7'),
      ('CI 10316', 'Ext. D & C Yellow 7'),
      ('CI 10316', 'Ext. D & C Yellow No. 7')
    ) AS v(inci_name, alias) WHERE v.inci_name = c.inci_name LOOP
      FOR v_source IN SELECT id FROM ingredients
        WHERE merged_into_id IS NULL AND id <> v_target AND inci_normalize(inci_name) = inci_normalize(a.alias)
        ORDER BY created_at, id LOOP
        PERFORM 1 FROM ingredients WHERE id IN (v_source, v_target) ORDER BY id FOR UPDATE;
        DELETE FROM ingredient_interactions WHERE (ingredient_a_id = v_source AND ingredient_b_id = v_target) OR (ingredient_a_id = v_target AND ingredient_b_id = v_source);
        DELETE FROM ingredient_interactions s WHERE v_source IN (s.ingredient_a_id, s.ingredient_b_id) AND EXISTS (
          SELECT 1 FROM ingredient_interactions t WHERE t.ingredient_a_id = least(v_target, CASE WHEN s.ingredient_a_id = v_source THEN s.ingredient_b_id ELSE s.ingredient_a_id END)
            AND t.ingredient_b_id = greatest(v_target, CASE WHEN s.ingredient_a_id = v_source THEN s.ingredient_b_id ELSE s.ingredient_a_id END));
        UPDATE ingredient_interactions SET ingredient_a_id = least(v_target, CASE WHEN ingredient_a_id = v_source THEN ingredient_b_id ELSE ingredient_a_id END),
          ingredient_b_id = greatest(v_target, CASE WHEN ingredient_a_id = v_source THEN ingredient_b_id ELSE ingredient_a_id END) WHERE v_source IN (ingredient_a_id, ingredient_b_id);
        UPDATE product_ingredients SET ingredient_id = v_target WHERE ingredient_id = v_source;
        UPDATE submission_tokens SET ingredient_id = v_target WHERE ingredient_id = v_source;
        UPDATE submission_tokens SET suggested_ingredient_id = v_target WHERE suggested_ingredient_id = v_source;
        INSERT INTO ingredient_aliases(ingredient_id, alias, alias_normalized)
          SELECT v_target, alias, alias_normalized FROM ingredient_aliases WHERE ingredient_id = v_source ON CONFLICT DO NOTHING;
        DELETE FROM ingredient_aliases WHERE ingredient_id = v_source;
        INSERT INTO ingredient_aliases(ingredient_id, alias, alias_normalized)
          SELECT v_target, inci_name, inci_normalize(inci_name) FROM ingredients WHERE id = v_source ON CONFLICT DO NOTHING;
        SELECT nullif(btrim(cosing_ref_no), '') INTO v_target_ref FROM ingredients WHERE id = v_target;
        SELECT nullif(btrim(cosing_ref_no), '') INTO v_ref FROM ingredients WHERE id = v_source;
        IF v_target_ref IS NULL AND v_ref IS NOT NULL THEN
          UPDATE ingredients SET merged_into_id = v_target, cosing_ref_no = NULL WHERE id = v_source;
          UPDATE ingredients SET cosing_ref_no = v_ref WHERE id = v_target;
        ELSE
          UPDATE ingredients SET merged_into_id = v_target WHERE id = v_source;
        END IF;
        UPDATE ingredients SET merged_into_id = v_target WHERE merged_into_id = v_source;
      END LOOP;
      IF inci_normalize(a.alias) <> '' AND NOT EXISTS (
        SELECT 1 FROM ingredients WHERE id = v_target AND inci_normalize(inci_name) = inci_normalize(a.alias)) THEN
        INSERT INTO ingredient_aliases(ingredient_id, alias, alias_normalized)
          VALUES (v_target, a.alias, inci_normalize(a.alias)) ON CONFLICT DO NOTHING;
      END IF;
    END LOOP;
  END LOOP;
END;
$seed$;
REVOKE ALL ON FUNCTION public.seed_fda_cosmetic_colorants() FROM PUBLIC, anon, authenticated, service_role;
SELECT public.seed_fda_cosmetic_colorants();
