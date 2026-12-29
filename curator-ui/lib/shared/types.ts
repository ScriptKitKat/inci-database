export type Brand = { id: string; name: string; website: string | null };
export type Product = {
  id: string;
  brand_id: string;
  name: string;
  barcode: string | null;
};
export type Ingredient = {
  origin_submission_id?: string | null;
  id: string;
  inci_name: string;
  cosing_ref_no: string | null;
  cas_no: string | null;
  ec_no: string | null;
  verified_at: string | null;
  verified_by: string | null;
  merged_into_id: string | null;
  created_at: string;
};
export type Alias = { id: string; ingredient_id: string; alias: string };
export type Profile = {
  ingredient_id: string;
  rating: string;
  summary: string;
  source_id: string | null;
};
export type Formula = {
  id: string;
  product_id: string;
  version: number;
  is_current: boolean;
  submission_id: string | null;
};
export type FormulaItem = {
  position: number;
  raw_text: string;
  ingredient_id: string | null;
  is_optional: boolean;
};
export type Token = {
  id: string;
  submission_id: string;
  position: number;
  raw_text: string;
  ingredient_id: string | null;
  suggested_ingredient_id: string | null;
  resolution: string;
  evidence: { is_optional?: boolean } | null;
};
export type SubmissionFlag = {
  code: string;
  severity: "high" | "medium" | "low";
  message: string;
  token_positions: number[];
};
export type Submission = {
  check_status?: "unchecked" | "clean" | "flagged";
  check_flags?: SubmissionFlag[];
  checked_at?: string | null;
  flags_acknowledged_at?: string | null;
  flags_acknowledged_by?: string | null;
  curator_draft?: Omit<
    import("./submission-draft/payload").SubmissionDraft,
    "tokens"
  > | null;
  id: string;
  brand_name: string;
  product_name: string;
  status: string;
  created_at: string;
  product_id: string | null;
  reject_reason: string | null;
};
export type Job = {
  submission_id: string;
  attempts: number;
  last_error: string | null;
  locked_at: string | null;
};
export type Audit = {
  id: string;
  entity_type: string;
  entity_id: string;
  action: string;
  before: unknown;
  after: Record<string, unknown> | null;
  actor: string | null;
  reason: string | null;
  created_at: string;
  payload: { reverted_audit_id?: string };
};
export type ProposalItem = { kind: string; source_url?: string } & Record<
  string,
  string | number | undefined
>;
export type Draft = {
  id: string;
  ingredient_id: string;
  proposal: ProposalItem[];
  status: string;
  created_at: string;
};
export type Tag = { id: string; type: string; label: string };
export type FunctionRow = {
  id: string;
  code: string;
  label: string;
  description: string | null;
};
export type Source = { id: string; url: string; title: string | null };
export type Note = {
  id: string;
  ingredient_id: string;
  kind: string;
  body: string;
  sort_order: number;
  source_id: string | null;
};
export type Warning = {
  id: string;
  ingredient_id: string;
  kind: string;
  scope: string | null;
  severity: string;
  message: string;
  source_id: string | null;
};
export type Regulation = {
  id: string;
  ingredient_id: string;
  authority: string;
  status: string;
  annex_ref: string | null;
  max_concentration: string | null;
  conditions: string | null;
  checked_at: string;
  source_id: string | null;
};
export type Interaction = {
  id: string;
  ingredient_a_id: string;
  ingredient_b_id: string;
  kind: string;
  message: string;
  source_id: string | null;
};
export type EuAnnexEntry = {
  ingredient_id: string;
  annex: "II" | "III" | "IV" | "V" | "VI";
  reference_no: string;
  status: "prohibited" | "restricted" | "allowed";
  max_concentration: string | null;
  product_types: string | null;
  conditions: string | null;
};
export type RegulatoryFlag = {
  ingredient_id: string;
  reference_key: string;
  label: string;
} & (
  | {
      source: "eu_fragrance_allergen";
      details: {
        leave_on_threshold_percent: number;
        rinse_off_threshold_percent: number;
      };
    }
  | {
      source: "echa_skin_sensitizer";
      details: { classification: string; hazard_statement: string };
    }
  | {
      source: "fda_cosmetic";
      details: { status: "prohibited" | "restricted"; summary: string };
    }
);
export type Snapshot = {
  brands: Brand[];
  products: Product[];
  ingredients: Ingredient[];
  ingredient_aliases: Alias[];
  ingredient_profiles: Profile[];
  product_formulas: Formula[];
  product_ingredients: (FormulaItem & { formula_id: string })[];
  submissions: Submission[];
  submission_jobs: Job[];
  submission_tokens: Token[];
  audit_log: Audit[];
  ingredient_drafts: Draft[];
  tags: Tag[];
  functions: FunctionRow[];
  sources: Source[];
  ingredient_notes: Note[];
  ingredient_warnings: Warning[];
  ingredient_regulations: Regulation[];
  ingredient_eu_annex_entries: EuAnnexEntry[];
  ingredient_regulatory_flags: RegulatoryFlag[];
  ingredient_interactions: Interaction[];
  ingredient_sources: {
    ingredient_id: string;
    source_id: string;
    supports: string;
  }[];
  ingredient_functions: {
    ingredient_id: string;
    function_id: string;
    source_id: string | null;
  }[];
  ingredient_tags: {
    ingredient_id: string;
    tag_id: string;
    source_id: string | null;
  }[];
  submission_photos: {
    submission_id: string;
    storage_path: string;
    sort_order: number;
    url?: string | null;
  }[];
  product_images: {
    id: string;
    product_id: string;
    storage_path: string;
    sort_order: number;
    url?: string;
  }[];
};
export type BrandChoice =
  { id: string; name?: never } | { name: string; id?: never };
export const rpcNames = [
  "create_brand",
  "update_brand",
  "create_product_manual",
  "update_product",
  "update_formula_ingredients",
  "create_ingredient",
  "update_ingredient",
  "verify_ingredient",
  "unverify_ingredient",
  "merge_ingredient",
  "add_ingredient_alias",
  "remove_ingredient_alias",
  "upsert_ingredient_profile",
  "delete_ingredient_profile",
  "set_ingredient_functions",
  "set_ingredient_tags",
  "upsert_ingredient_note",
  "delete_ingredient_note",
  "upsert_ingredient_warning",
  "delete_ingredient_warning",
  "upsert_ingredient_regulation",
  "delete_ingredient_regulation",
  "upsert_ingredient_interaction",
  "delete_ingredient_interaction",
  "add_ingredient_source",
  "remove_ingredient_source",
  "upsert_tag",
  "rename_tag",
  "upsert_function",
  "rename_function",
  "retry_submission_job",
  "rematch_submission_tokens",
  "rematch_open_submissions",
  "decide_submission",
  "acknowledge_submission_flags",
  "recheck_submission",
  "publish_ingredient_draft",
  "discard_ingredient_draft",
  "undo_audit_log_entry",
  "delete_product",
  "delete_ingredient",
  "delete_brand",
] as const;
export type RpcName = (typeof rpcNames)[number];
export type Result = { data?: unknown; error?: string; message?: string };
