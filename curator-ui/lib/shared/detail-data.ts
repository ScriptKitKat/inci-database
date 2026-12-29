import type { Snapshot } from "./types";

type IngredientChildTable = {
  [K in keyof Snapshot]: Snapshot[K][number] extends {
    ingredient_id: string | null;
  }
    ? K
    : never;
}[keyof Snapshot];

export const ingredientChildTables = [
  "ingredient_profiles",
  "ingredient_drafts",
  "ingredient_notes",
  "ingredient_warnings",
  "ingredient_regulations",
  "ingredient_eu_annex_entries",
  "ingredient_regulatory_flags",
  "ingredient_sources",
  "ingredient_functions",
  "ingredient_tags",
  "product_ingredients",
] as const satisfies readonly IngredientChildTable[];

export const ingredientDetailTables = [
  "ingredients",
  "ingredient_aliases",
  "tags",
  "functions",
  "sources",
  "ingredient_interactions",
  "submission_tokens",
  ...ingredientChildTables,
] as const satisfies readonly (keyof Snapshot)[];

export type IngredientDetailData = Pick<
  Snapshot,
  | (typeof ingredientDetailTables)[number]
  | "product_formulas"
  | "products"
  | "submissions"
  | "audit_log"
>;

export const submissionDetailTables = [
  "submissions",
  "submission_tokens",
  "submission_jobs",
  "submission_photos",
  "brands",
  "products",
  "ingredients",
  "ingredient_aliases",
  "audit_log",
] as const satisfies readonly (keyof Snapshot)[];

export type SubmissionDetailData = Pick<
  Snapshot,
  (typeof submissionDetailTables)[number]
>;

export const productDetailTables = [
  "products",
  "brands",
  "ingredients",
  "ingredient_aliases",
  "product_formulas",
  "product_images",
  "audit_log",
] as const satisfies readonly (keyof Snapshot)[];

export type ProductDetailData = Pick<
  Snapshot,
  (typeof productDetailTables)[number] | "product_ingredients"
>;

export type BrandDetailData = Pick<
  Snapshot,
  "brands" | "products" | "audit_log"
>;
export type DraftDetailData = Pick<
  Snapshot,
  "ingredient_drafts" | "ingredients" | "ingredient_aliases" | "functions"
>;
