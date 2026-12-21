import type { Alias, Brand, BrandChoice, Ingredient, Snapshot } from "./types";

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
export function submissionRows(data: Snapshot, tab: string) {
  const failed = new Set(
    data.submission_jobs
      .filter((j) => j.last_error !== null || j.attempts >= 3)
      .map((j) => j.submission_id),
  );
  return data.submissions.filter((s) =>
    tab === "failed"
      ? s.status === "pending" && failed.has(s.id)
      : s.status === tab,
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
