export const bulkOperations = {
  product: [{ value: "unpublish", label: "Pull back" }, { value: "republish", label: "Republish" }],
  ingredient: [{ value: "retire", label: "Retire" }, { value: "restore", label: "Restore" }],
  ingredient_function: [{ value: "retire", label: "Retire" }, { value: "restore", label: "Restore" }, { value: "merge", label: "Merge into survivor" }],
  brand: [{ value: "merge", label: "Merge into survivor" }],
} as const;

export type BulkEntity = keyof typeof bulkOperations;
export type BulkOperation<E extends BulkEntity = BulkEntity> = (typeof bulkOperations)[E][number]["value"];
export type BulkRequest = { entity: BulkEntity; operation: BulkOperation; ids: string[]; target: string | null };
export type BulkItem = { id: string; label: string; ok: boolean; error: string | null; affected: number | null };
export type BulkPreview = { items: BulkItem[]; expected: Record<string, string> };
export type BulkTarget = { id: string; label: string };

export const maxBulkSelection = 100;

export function validBulkRequest(request: BulkRequest) {
  const operations: readonly { value: string }[] = bulkOperations[request.entity] || [];
  return operations.some((operation) => operation.value === request.operation)
    && request.ids.length >= 1 && request.ids.length <= maxBulkSelection
    && (request.operation === "merge") === Boolean(request.target);
}

const fieldLabels: Record<string, string> = {
  unpublish: "Pulled back", republish: "Republished", revise_ingredients: "Revised ingredients", update_details: "Updated details", undo: "Undo",
  retire: "Retired", restore: "Restored", update_information: "Updated information", update_writeup: "Updated writeup", rename: "Renamed",
  add_alias: "Added alias", remove_alias: "Removed alias", upsert_tag: "Saved tag draft", publish_tag: "Published tag", unpublish_tag: "Unpublished tag",
  remove_tag: "Removed tag draft", tag: "Tag", merge: "Merged into survivor", merge_into: "Absorbed a merge", update: "Updated",
  published: "Published", unpublished_reason: "Pull-back reason", unpublished_at: "Pulled back at",
  ingredient_ids: "Ingredient IDs (in order)", name: "Name", brand_id: "Brand ID", slug: "Slug", short_description: "Short description",
  retired: "Retired", retired_reason: "Retirement reason", retired_at: "Retired at", rating: "Rating", functions: "Functions",
  quick_facts: "Quick facts", summary: "Summary", details: "Details", inci_name: "INCI name", alias: "Alias",
};

export function fieldLabel(key: string) {
  return fieldLabels[key] || key;
}

export function formatValue(value: unknown): string {
  if (value === null || value === undefined) return "—";
  if (Array.isArray(value)) return value.length ? value.map(formatValue).join(" → ") : "—";
  if (typeof value === "object") return JSON.stringify(value);
  return String(value);
}

export function countLabel(count: number, noun: string) {
  return `${count} ${noun}${count === 1 ? "" : "s"}`;
}
