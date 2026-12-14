UPDATE ingredient_tag_catalog
SET requires_citation = (slug = 'pore_clogging')
WHERE requires_citation IS DISTINCT FROM (slug = 'pore_clogging');
