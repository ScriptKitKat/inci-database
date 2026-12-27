import type { BrandChoice } from "../types";

export type DraftToken = {
  id: string;
  position: number;
  raw_text: string;
  resolution: string;
  ingredient_id: string | null;
  is_optional: boolean;
};
export type SubmissionDraft = {
  brand: BrandChoice | null;
  productName: string;
  barcode: string;
  tokens: DraftToken[];
};
export type DraftBatch = {
  clientId: string;
  revision: number;
  draft: SubmissionDraft;
};
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const isUuid = (value: unknown): value is string =>
  typeof value === "string" && uuid.test(value);
const object = (value: unknown): value is Record<string, unknown> =>
  !!value && typeof value === "object" && !Array.isArray(value);
const text = (value: unknown, length: number): value is string =>
  typeof value === "string" && value.length <= length;

export function parseDraftBatch(value: unknown): DraftBatch {
  if (
    !object(value) ||
    !isUuid(value.clientId) ||
    !Number.isSafeInteger(value.revision) ||
    Number(value.revision) < 0 ||
    !object(value.draft)
  )
    throw new Error("Invalid draft batch");
  const draft = value.draft;
  if (
    !text(draft.productName, 1000) ||
    !text(draft.barcode, 1000) ||
    !Array.isArray(draft.tokens) ||
    draft.tokens.length > 500 ||
    !(
      draft.brand === null ||
      (object(draft.brand) &&
        ((isUuid(draft.brand.id) && draft.brand.name === undefined) ||
          (text(draft.brand.name, 1000) && draft.brand.id === undefined)))
    )
  )
    throw new Error("Invalid product identity");
  const ids = new Set<string>();
  for (const [position, token] of draft.tokens.entries()) {
    if (
      !object(token) ||
      !isUuid(token.id) ||
      ids.has(token.id) ||
      token.position !== position ||
      !text(token.raw_text, 1000) ||
      !token.raw_text.trim() ||
      !["pending", "matched", "new", "junk"].includes(
        String(token.resolution),
      ) ||
      !(token.ingredient_id === null || isUuid(token.ingredient_id)) ||
      (token.resolution !== "matched" && token.ingredient_id !== null) ||
      typeof token.is_optional !== "boolean"
    )
      throw new Error("Invalid ingredient rows");
    ids.add(token.id);
  }
  return value as DraftBatch;
}
