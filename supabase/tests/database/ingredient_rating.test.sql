BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SELECT plan(4);

SELECT is(
  enum_range(NULL::public.ingredient_rating)::TEXT,
  '{ew_ew,neutral,goodie,wowza}',
  'fresh migration replay produces exactly the live rating labels in order'
);
SELECT col_type_is(
  'public', 'ingredient_information', 'rating', 'ingredient_rating',
  'the rating column uses the canonical enum'
);
SELECT ok(
  to_regtype('public.ingredient_rating_legacy') IS NULL,
  'the legacy enum is removed without leftover types'
);

SELECT results_eq(
  $$SELECT value::public.ingredient_rating::TEXT
    FROM unnest(ARRAY['ew_ew','neutral','goodie','wowza',NULL]) WITH ORDINALITY AS ratings(value, position)
    ORDER BY position$$,
  $$VALUES ('ew_ew'::TEXT), ('neutral'), ('goodie'), ('wowza'), (NULL)$$,
  'all four ratings and unrated values round-trip through the enum'
);

SELECT * FROM finish();
ROLLBACK;
