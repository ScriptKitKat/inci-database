export type CleanupPreview = {
  errors: string[];
  usage_count?: number;
  product_lines?: { source_line: { position: number }; product_name: string; target_lines: unknown[]; resolution: string }[];
  aliases?: { alias: string; language: string; resolution: string }[];
  source_name_alias?: string;
  alias_conflicts?: { alias: string; other_ingredient: string }[];
  fields?: { section: string; field: string; source: unknown; target: unknown; resolution: string }[];
  conflicts?: { name: string }[];
};

export type CleanupRequest =
  | { kind: "ingredientMerge" | "brandMerge"; source: string; target: string }
  | { kind: "function"; source: string; operation: "rename" | "merge" | "retire" | "restore"; target: string };

export type CatalogFunction = { id: string; slug: string; retired: boolean; merged_into_slug: string | null; usage: number };
export type CatalogBrand = { id: string; name: string; slug: string; retired: boolean; merged_into_id: string | null; usage: number };

export function validCuratorReason(reason: string) {
  return reason.trim().length >= 10;
}
