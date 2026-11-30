export type ProductSource = "Auto-approved by pipeline" | "Curator-approved" | "Unknown";

export function classifyProductSource(actor: string | null | undefined): ProductSource {
  if (!actor?.trim()) return "Unknown";
  return actor === "worker" || actor === "service" ? "Auto-approved by pipeline" : "Curator-approved";
}

export function productPage(value: unknown): number {
  const page = typeof value === "number" || typeof value === "string" ? Number(value) : NaN;
  return Number.isSafeInteger(page) && page > 0 && page <= Math.floor(Number.MAX_SAFE_INTEGER / 50) ? page : 1;
}
