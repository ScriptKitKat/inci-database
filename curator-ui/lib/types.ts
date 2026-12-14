import type { IngredientRating } from "./ingredient-rating";
import type { ProductSource } from "./product-source";

type Evidence = {
  source: string;
  found: boolean;
  canonical?: string;
  confidence?: number;
};

export type SubmissionToken = {
  id: string;
  position: number;
  raw_token: string;
  normalized_token: string;
  matched_ingredient_id: string | null;
  matched_name?: string | null;
  match_type: string | null;
  match_confidence: number | null;
  resolution: string;
  canonical_name: string | null;
  evidence: Evidence[];
  escalation?: string | null;
};

export type SubmissionSource = "search" | "scan" | null;

type Submission = {
  id: string;
  brand_name: string;
  product_name: string;
  submitted_by: string | null;
  raw_ingredient_text: string;
  status: string;
  verification: Record<string, unknown>;
  created_at: string;
  source: SubmissionSource;
  label_photo_path: string | null;
  front_photo_path: string | null;
};

export type SubmissionPhoto = { label: string; url: string | null };

export type DetailData = {
  submission: Submission;
  tokens: SubmissionToken[];
  trigger: string | null;
  approvedSourceDomain: string | null;
  similarProduct: { id: string; name: string; brand: string } | null;
};

export type IngredientReview = {
  ingredientId: string;
  name: string;
  reason: string | null;
};

export type IngredientReviewFields = {
  rating: IngredientRating | null;
  functions: string[] | null;
  quick_facts: string[] | null;
  summary: string | null;
  details: string | null;
};

export type IngredientReviewDetail = {
  pendingReview: boolean;
  ingredient: { id: string; inci_name: string };
  reason: string | null;
  proposal: Record<string, unknown> | null;
  information: (Pick<IngredientReviewFields, "rating" | "functions"> & {
    cosing_information?: Record<string, unknown>;
  }) | null;
  writeup: (Omit<IngredientReviewFields, "rating" | "functions"> & {
    editorial_metadata: Record<string, unknown>;
  }) | null;
  allowedFunctions: string[];
};

export type RecentlyAddedProduct = {
  published: boolean;
  id: string;
  name: string;
  brand: string;
  addedAt: string;
  ingredientCount: number;
  source: ProductSource;
  submissionId: string | null;
};

export type RecentlyAddedProductDetail = RecentlyAddedProduct & {
  brandId: string;
  shortDescription: string | null;
  rawIngredientText: string | null;
  ingredients: {
    ingredientId: string;
    id: string;
    position: number;
    name: string;
    rating: string | null;
    functions: string[] | null;
  }[];
};

export type Brand = { id: string; name: string };
export type ProductAudit = {
  id: string;
  action: string;
  actor: string;
  before: Record<string, unknown>;
  after: Record<string, unknown>;
  reason: string | null;
  created_at: string;
};
export type UndoChangeLine = { field: string; current: unknown; restored: unknown };
export type UndoPlan = { audit_id: string; ok: boolean; error: string | null; changes: UndoChangeLine[] };
export type HistoryEntry = ProductAudit & { undoes_id: string | null; undo: UndoPlan };

export type IngredientTagSource = { name?: string; url?: string; reference?: string };
export type IngredientTag = {
  tag: string;
  source: IngredientTagSource | null;
  origin: "import" | "llm" | "curator";
  review_status: "draft" | "published";
  reviewed_by: string | null;
  reviewed_at: string | null;
  review_note: string | null;
};
export type IngredientTagCatalogEntry = { slug: string; label: string; kind: "watch" | "active"; active: boolean };

export type IngredientWorkspace = {
  ingredient: { id: string; inci_name: string; slug: string; retired: boolean; retired_reason: string | null; retired_at: string | null };
  aliases: { alias: string; alias_type: string; language: string }[];
  products: { id: string; name: string; published: boolean }[];
  tags: IngredientTag[];
  tagCatalog: IngredientTagCatalogEntry[];
  history: HistoryEntry[];
};
