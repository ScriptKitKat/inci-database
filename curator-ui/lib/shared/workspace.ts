import type {
  Alias,
  Audit,
  Brand,
  BrandChoice,
  Draft,
  Ingredient,
  Snapshot,
  Source,
  Token,
} from "./types";

export function isCurator(
  user: { app_metadata?: Record<string, unknown> } | null | undefined,
) {
  return user?.app_metadata?.glowly_curator === true;
}
export function ingredientDisplayName(name: string) {
  return name
    .trim()
    .replace(/\s+/g, " ")
    .toLowerCase()
    .replace(/[a-z]+/g, (word) =>
      /^(ci|peg|ppg|edta|bha|bht|dna|rna|pca|pvp|vp|va)$/.test(word)
        ? word.toUpperCase()
        : word[0].toUpperCase() + word.slice(1),
    );
}
export function stripParentheticalAliases(name: string) {
  return name
    .replace(/\s*\([A-Za-z][A-Za-z\s.'-]*\)\s*/g, " ")
    .replace(/\s+/g, " ")
    .trim();
}
export function normalizeIngredientQuery(value: string) {
  return value
    .normalize("NFKD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase()
    .replace(/[^a-z0-9 ]/g, "")
    .replace(/ +/g, " ")
    .trim();
}
export function ingredientAliasGroups(aliases: Alias[]) {
  const groups = new Map<string, Alias[]>();
  for (const alias of aliases) {
    const group = groups.get(alias.ingredient_id) ?? [];
    group.push(alias);
    groups.set(alias.ingredient_id, group);
  }
  return groups;
}
export function ingredientAliases(
  aliases: Alias[],
  ingredientId: string,
  query = "",
) {
  const words = normalizeIngredientQuery(query).split(/\s+/).filter(Boolean);
  const matches = (alias: Alias) =>
    words.every((word) => normalizeIngredientQuery(alias.alias).includes(word));
  return aliases
    .filter((a) => a.ingredient_id === ingredientId)
    .sort(
      (a, b) =>
        Number(matches(b)) - Number(matches(a)) ||
        a.alias.localeCompare(b.alias),
    );
}
export function searchIngredients(
  ingredients: Ingredient[],
  aliases: Alias[],
  query: string,
  exclude?: string,
) {
  const term = normalizeIngredientQuery(query);
  const words = term.split(/\s+/).filter(Boolean);
  const allWords = (value: string) =>
    words.every((word) => value.includes(word));
  const groups = ingredientAliasGroups(aliases);
  const ranked = ingredients
    .filter((i) => !i.merged_into_id && i.id !== exclude)
    .map((ingredient) => {
      const name = normalizeIngredientQuery(ingredient.inci_name);
      const names = (groups.get(ingredient.id) ?? []).map((a) =>
        normalizeIngredientQuery(a.alias),
      );
      const combined = [name, ...names].join(" ");
      const rank =
        name === term
          ? 0
          : names.includes(term)
            ? 1
            : name.startsWith(term) || names.some((a) => a.startsWith(term))
              ? 2
              : allWords(name)
                ? 3
                : allWords(combined)
                  ? 4
                  : 5;
      return { ingredient, rank };
    });
  return ranked
    .filter((r) => r.rank < 5)
    .sort(
      (a, b) =>
        a.rank - b.rank ||
        a.ingredient.inci_name.localeCompare(b.ingredient.inci_name),
    )
    .map((r) => r.ingredient);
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
  data: Pick<Snapshot, "submissions">,
  status: "ready" | HistoryStatus,
) {
  return data.submissions
    .filter((s) => s.status === status)
    .sort((a, b) => a.created_at.localeCompare(b.created_at));
}
export function failedSubmissions(
  data: Pick<Snapshot, "submissions" | "submission_jobs">,
) {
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

export function processingSubmissions(
  data: Pick<Snapshot, "submissions" | "submission_jobs">,
) {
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
export function reviewTokens(tokens: Token[], submissionId: string) {
  return tokens
    .filter((token) => token.submission_id === submissionId)
    .sort((a, b) => a.position - b.position)
    .map((token) => {
      const suggested = token.ingredient_id ?? token.suggested_ingredient_id;
      return {
        ...token,
        ingredient_id:
          token.resolution === "pending"
            ? suggested
            : token.resolution === "matched"
              ? token.ingredient_id
              : null,
        resolution:
          token.resolution === "pending" && suggested
            ? "matched"
            : token.resolution,
      };
    });
}
export function moveToken(ids: string[], fromId: string, toId: string) {
  const from = ids.indexOf(fromId);
  const to = ids.indexOf(toId);
  if (from < 0 || to < 0 || from === to) return ids;
  const next = ids.filter((id) => id !== fromId);
  next.splice(to, 0, fromId);
  return next;
}
export function shiftToken(ids: string[], id: string, direction: -1 | 1) {
  const from = ids.indexOf(id);
  const to = from + direction;
  if (from < 0 || to < 0 || to >= ids.length) return ids;
  return moveToken(ids, id, ids[to]);
}
export function applyTokenOrder<T extends { id: string }>(
  tokens: T[],
  order: string[] | null,
) {
  if (
    !order ||
    order.length !== tokens.length ||
    tokens.some((t) => !order.includes(t.id))
  )
    return tokens;
  return order.map((id) => tokens.find((t) => t.id === id)!);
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
export function cosingRefFromText(text: string | null | undefined) {
  if (!text) return null;
  return (
    cosingRefFromUrl(text) ??
    /(?:^|[\s\u00b7])Reference\s+(\d+)(?!\w)/i.exec(text)?.[1] ??
    null
  );
}
function cachedCosingLookup(audit: Audit[], inciName: string) {
  const name = inciName.trim().toLowerCase();
  const lookup = audit
    .filter(
      (row) =>
        row.entity_type === "cosing_lookup" &&
        String(row.after?.name ?? "")
          .trim()
          .toLowerCase() === name,
    )
    .sort(
      (a, b) =>
        b.created_at.localeCompare(a.created_at) || b.id.localeCompare(a.id),
    )[0];
  const result = lookup?.after?.result;
  return result && typeof result === "object" && !Array.isArray(result)
    ? (result as Record<string, unknown>)
    : null;
}
export function cachedCosingRef(audit: Audit[], inciName: string) {
  const cached = cachedCosingLookup(audit, inciName);
  if (!cached) return null;
  const ref = String(cached.ref_no ?? "").trim();
  if (/^\d+$/.test(ref)) return ref;
  return typeof cached.url === "string" ? cosingRefFromUrl(cached.url) : null;
}
export function ingredientCosingRef(
  ingredient: Pick<Ingredient, "id" | "inci_name" | "cosing_ref_no">,
  data: {
    sources: Pick<Source, "id" | "url" | "title">[];
    ingredient_sources: Pick<
      Snapshot["ingredient_sources"][number],
      "ingredient_id" | "source_id"
    >[];
    audit_log: Audit[];
  },
) {
  const stored = ingredient.cosing_ref_no?.trim();
  if (stored) return stored;
  const sourceIds = new Set(
    data.ingredient_sources
      .filter((link) => link.ingredient_id === ingredient.id)
      .map((link) => link.source_id),
  );
  for (const source of data.sources) {
    if (!sourceIds.has(source.id)) continue;
    const ref = cosingRefFromUrl(source.url) ?? cosingRefFromText(source.title);
    if (ref) return ref;
  }
  return cachedCosingRef(data.audit_log, ingredient.inci_name);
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
  data: Pick<
    Snapshot,
    | "ingredients"
    | "ingredient_aliases"
    | "ingredient_profiles"
    | "ingredient_drafts"
  >,
  query: string,
  filter: string,
  sort: string,
) {
  const matchingIngredients = searchIngredients(
    data.ingredients.map((i) => ({ ...i, merged_into_id: null })),
    data.ingredient_aliases,
    query,
  );
  const matches = new Set(matchingIngredients.map((i) => i.id));
  const ranks = new Map(matchingIngredients.map((i, index) => [i.id, index]));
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
      if (query.trim()) return (ranks.get(a.id) ?? 0) - (ranks.get(b.id) ?? 0);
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
