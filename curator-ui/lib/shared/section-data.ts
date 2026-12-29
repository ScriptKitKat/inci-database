import type { Snapshot } from "./types";

export const sectionTables = {
  submissions: ["submissions", "submission_jobs"],
  brands: ["brands", "products"],
  ingredients: [
    "ingredient_eu_annex_entries",
    "ingredient_regulatory_flags",
    "ingredients",
    "ingredient_aliases",
    "ingredient_profiles",
    "ingredient_drafts",
  ],
  products: [
    "brands",
    "products",
    "ingredients",
    "ingredient_aliases",
    "product_formulas",
    "product_ingredients",
  ],
  activity: [
    "audit_log",
    "ingredients",
    "ingredient_drafts",
    "products",
    "brands",
    "submissions",
  ],
  "to-verify": [
    "submissions",
    "ingredients",
    "product_ingredients",
    "product_formulas",
    "sources",
    "ingredient_sources",
    "audit_log",
  ],
  "ai-drafts": [
    "ingredients",
    "ingredient_profiles",
    "ingredient_drafts",
    "product_ingredients",
    "tags",
    "functions",
    "ingredient_tags",
    "ingredient_functions",
    "ingredient_notes",
    "ingredient_warnings",
    "ingredient_regulations",
    "ingredient_interactions",
  ],
} as const satisfies Record<string, readonly (keyof Snapshot)[]>;

export type Section = keyof typeof sectionTables;
export type SectionData<S extends Section> = Pick<
  Snapshot,
  (typeof sectionTables)[S][number]
>;
