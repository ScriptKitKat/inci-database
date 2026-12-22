import type {
  Alias,
  Audit,
  Brand,
  BrandChoice,
  Draft,
  Ingredient,
  Snapshot,
  Token,
} from "./types";

export function isCurator(
  user: { app_metadata?: Record<string, unknown> } | null | undefined,
) {
  return user?.app_metadata?.glowly_curator === true;
}
export function searchIngredients(
  ingredients: Ingredient[],
  aliases: Alias[],
  query: string,
  exclude?: string,
) {
  const term = query.trim().toLocaleLowerCase();
  const matches = new Set(
    aliases
      .filter((a) => a.alias.toLocaleLowerCase().includes(term))
      .map((a) => a.ingredient_id),
  );
  return ingredients.filter(
    (i) =>
      !i.merged_into_id &&
      i.id !== exclude &&
      (i.inci_name.toLocaleLowerCase().includes(term) || matches.has(i.id)),
  );
}
export function brandMatches(brands: Brand[], query: string) {
  const normalized = query.trim().toLocaleLowerCase();
  return {
    matches: brands.filter((b) =>
      b.name.toLocaleLowerCase().includes(normalized),
    ),
    canCreate:
      !!normalized &&
      !brands.some((b) => b.name.toLocaleLowerCase() === normalized),
  };
}
export function brandPayload(choice: BrandChoice | null) {
  return {
    p_brand_id: choice?.id ?? null,
    p_brand_name: choice?.name?.trim() ?? null,
  };
}
export function instantAllowed(ids: string[]) {
  return ids.length >= 1 && ids.length <= 5;
}
export const historyStatuses = [
  "approved",
  "rejected",
  "duplicate",
  "pending",
] as const;
export type HistoryStatus = (typeof historyStatuses)[number];
export function submissionRows(
  data: Snapshot,
  status: "ready" | HistoryStatus,
) {
  return data.submissions
    .filter((s) => s.status === status)
    .sort((a, b) => a.created_at.localeCompare(b.created_at));
}
export function failedSubmissions(data: Snapshot) {
  return data.submissions
    .filter((s) => s.status === "pending")
    .flatMap((submission) => {
      const job = data.submission_jobs.find(
        (j) =>
          j.submission_id === submission.id &&
          (j.last_error !== null || j.attempts >= 3),
      );
      return job ? [{ submission, job }] : [];
    });
}

export function processingSubmissions(data: Snapshot) {
  return data.submissions
    .filter((s) => s.status === "pending")
    .flatMap((submission) => {
      const job = data.submission_jobs.find(
        (j) => j.submission_id === submission.id,
      ) ?? {
        submission_id: submission.id,
        attempts: 0,
        last_error: null,
        locked_at: null,
      };
      if (job.last_error !== null || job.attempts >= 3) return [];
      return [
        {
          submission,
          job,
          status: job.locked_at ? ("running" as const) : ("queued" as const),
        },
      ];
    });
}
export type TokenEdit = { resolution: string; ingredient_id: string | null };
export function reviewTokens(
  tokens: Token[],
  submissionId: string,
  edits: Record<number, TokenEdit>,
) {
  return tokens
    .filter((t) => t.submission_id === submissionId)
    .sort((a, b) => a.position - b.position)
    .map((t) => {
      const suggested = t.ingredient_id ?? t.suggested_ingredient_id;
      return {
        ...t,
        ...(edits[t.position] ?? {
          ingredient_id: suggested,
          resolution:
            t.resolution === "pending" && suggested ? "matched" : t.resolution,
        }),
      };
    });
}
const cosingDetails =
  "https://ec.europa.eu/growth/tools-databases/cosing/details/";
export function cosingDetailsUrl(ref: string) {
  return cosingDetails + ref;
}
export function cosingRefFromUrl(url: string) {
  return (
    /^https?:\/\/ec\.europa\.eu\/growth\/tools-databases\/cosing\/details\/(\d+)\/?(?:[?#]\S*)?$/.exec(
      url.trim(),
    )?.[1] ?? null
  );
}
export type CosingSource = { url: string; ref: string };
export function syncCosingSource(
  current: CosingSource,
  change: { url: string } | { ref: string },
): CosingSource {
  if ("url" in change)
    return {
      url: change.url,
      ref: cosingRefFromUrl(change.url) ?? current.ref,
    };
  const ref = change.ref.trim();
  return /^\d+$/.test(ref) &&
    (!current.url.trim() || cosingRefFromUrl(current.url) !== null)
    ? { ref: change.ref, url: cosingDetailsUrl(ref) }
    : { ...current, ref: change.ref };
}
export const reversibleAuditActions = [
  "create",
  "update",
  "upsert",
  "delete",
  "rename",
  "unverify",
  "edit_formula",
  "add_alias",
  "remove_alias",
  "upsert_profile",
  "delete_profile",
  "set_functions",
  "set_tags",
  "upsert_note",
  "delete_note",
  "upsert_warning",
  "delete_warning",
  "upsert_regulation",
  "delete_regulation",
  "add_source",
  "remove_source",
];
const reversibleEntityTypes = [
  "brand",
  "product",
  "product_formula",
  "ingredient",
  "ingredient_profile",
  "ingredient_alias",
  "ingredient_function",
  "ingredient_tag",
  "ingredient_note",
  "ingredient_warning",
  "ingredient_regulation",
  "ingredient_source",
  "ingredient_interaction",
  "tag",
  "function",
];
export type UndoState = "reversible" | "undone" | "not_reversible";
export function auditUndoState(row: Audit, log: Audit[]): UndoState | null {
  if (row.action === "undo") return null;
  if (
    row.action === "delete" &&
    ["product", "ingredient", "brand"].includes(row.entity_type)
  )
    return "not_reversible";
  if (
    log.some(
      (a) => a.action === "undo" && a.payload?.reverted_audit_id === row.id,
    )
  )
    return "undone";
  return reversibleAuditActions.includes(row.action) &&
    reversibleEntityTypes.includes(row.entity_type) &&
    (row.before != null || row.after != null)
    ? "reversible"
    : "not_reversible";
}
function auditSnapshot(row: Audit): Record<string, unknown> {
  const value = row.after ?? row.before;
  return value && typeof value === "object" && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : {};
}
export function auditIngredientId(row: Audit, drafts: Draft[]) {
  if (row.entity_type === "ingredient") return row.entity_id;
  if (row.entity_type === "ingredient_draft")
    return drafts.find((d) => d.id === row.entity_id)?.ingredient_id ?? null;
  const snapshot = auditSnapshot(row);
  const id = snapshot.ingredient_id ?? snapshot.ingredient_a_id;
  return row.entity_type.startsWith("ingredient_") && typeof id === "string"
    ? id
    : null;
}
export function auditTouches(row: Audit, entityId: string, drafts: Draft[]) {
  const snapshot = auditSnapshot(row);
  return (
    row.entity_id === entityId ||
    auditIngredientId(row, drafts) === entityId ||
    (row.entity_type === "ingredient_interaction" &&
      snapshot.ingredient_b_id === entityId)
  );
}
export function ingredientRows(
  data: Snapshot,
  query: string,
  filter: string,
  sort: string,
) {
  const matches = new Set(
    searchIngredients(
      data.ingredients.map((i) => ({ ...i, merged_into_id: null })),
      data.ingredient_aliases,
      query,
    ).map((i) => i.id),
  );
  const rated = new Set(
    data.ingredient_profiles
      .filter((p) => p.rating !== "unrated")
      .map((p) => p.ingredient_id),
  );
  const pending = new Set(
    data.ingredient_drafts
      .filter((d) => d.status === "pending")
      .map((d) => d.ingredient_id),
  );
  return data.ingredients
    .filter(
      (i) =>
        matches.has(i.id) &&
        (filter === "merged"
          ? !!i.merged_into_id
          : !i.merged_into_id &&
            (filter === "all" ||
              (filter === "verified" && !!i.verified_at) ||
              (filter === "unverified" && !i.verified_at) ||
              (filter === "pending" && pending.has(i.id)))),
    )
    .sort((a, b) => {
      if (sort === "newest" || sort === "oldest")
        return (
          (sort === "newest" ? -1 : 1) *
          a.created_at.localeCompare(b.created_at)
        );
      if (sort === "unrated" && rated.has(a.id) !== rated.has(b.id))
        return Number(rated.has(a.id)) - Number(rated.has(b.id));
      return a.inci_name.localeCompare(b.inci_name);
    });
}
export function formulaPayload(
  items: {
    raw_text: string;
    ingredient_id: string | null;
    is_optional: boolean;
  }[],
) {
  return items.map((item, position) => ({
    position,
    raw_text: item.raw_text.trim(),
    ingredient_id: item.ingredient_id,
    is_optional: item.is_optional,
  }));
}
