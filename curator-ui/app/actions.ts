"use server";

import { persistSubmissionDraft } from "@/lib/server/submission-draft";
import type { DraftBatch } from "@/lib/shared/submission-draft/payload";
import { fetchCosingRecord, searchCosingByName } from "@/lib/server/cosing";
import {
  cosingRefFromText,
  ingredientCosingRef,
  normalizeIngredientQuery,
  stripParentheticalAliases,
} from "@/lib/shared/workspace";
import type { Audit, Source } from "@/lib/shared/types";
import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { requireCurator, sessionClient } from "@/lib/server/session";
import { isCurator, instantAllowed } from "@/lib/shared/workspace";
import { rpcNames, type Result, type RpcName } from "@/lib/shared/types";

export async function signIn(form: FormData) {
  const client = await sessionClient();
  const { data, error } = await client.auth.signInWithPassword({
    email: String(form.get("email")),
    password: String(form.get("password")),
  });
  if (error) redirect("/login?error=1");
  if (!isCurator(data.user)) {
    await client.auth.signOut();
    redirect("/login?unauthorized=1");
  }
  redirect("/submissions");
}
export async function signOut() {
  const { client } = await requireCurator();
  await client.auth.signOut();
  redirect("/login");
}
export async function callRpc(
  name: RpcName,
  params: Record<string, unknown>,
): Promise<Result> {
  const { client } = await requireCurator();
  if (!rpcNames.includes(name)) return { error: "Unknown curator action" };
  const { data, error } = await client.rpc(name, params);
  if (error) return { error: error.message };
  revalidatePath("/", "layout");
  if (name === "rematch_submission_tokens")
    return { data, message: `${data} token(s) matched` };
  if (name === "rematch_open_submissions")
    return {
      data,
      message: `${data?.[0]?.tokens_matched ?? 0} token(s) matched across ${data?.[0]?.submissions_checked ?? 0} submissions`,
    };
  return { data };
}
export async function runDrafts(
  ids: string[],
  background: boolean,
  limit?: number,
  sections?: string[],
): Promise<Result> {
  const { client } = await requireCurator();
  if (!background && !instantAllowed(ids))
    return { error: "Select 1–5 ingredients for instant drafts" };
  if (sections && sections.length === 0)
    return { error: "Choose at least one draft section" };
  const body = {
    ...(ids.length ? { ingredient_ids: ids } : { draft_limit: limit ?? 25 }),
    ...(sections ? { sections } : {}),
  };
  const { data, error } = await client.functions.invoke(
    background ? "dispatch-draft-batch" : "draft-ingredient",
    { body },
  );
  if (error) return { error: error.message };
  revalidatePath("/", "layout");
  const failures = Array.isArray(data?.results)
    ? data.results.filter((row: { error?: string }) => row.error)
    : [];
  return {
    data,
    message: background
      ? "Background batch dispatched"
      : `${data?.results?.length - failures.length} draft(s) created.${failures.length ? ` ${failures.length} skipped: ${failures.map((row: { error: string }) => row.error).join("; ")}` : ""}`,
  };
}
async function dispatchWorker(
  client: Awaited<ReturnType<typeof requireCurator>>["client"],
): Promise<Result> {
  const { error } = await client.functions.invoke("dispatch-draft-batch", {
    body: { mode: "pipeline" },
  });
  return error
    ? { error: error.message }
    : {
        message: "Worker run dispatched. Results appear here once it finishes.",
      };
}
export async function runWorker(): Promise<Result> {
  const { client } = await requireCurator();
  return dispatchWorker(client);
}
export async function retryAndRunWorker(submissionId: string): Promise<Result> {
  const { client } = await requireCurator();
  const { error } = await client.rpc("retry_submission_job", {
    p_id: submissionId,
  });
  if (error) return { error: error.message };
  revalidatePath("/", "layout");
  return dispatchWorker(client);
}
export async function suggestVocabulary(): Promise<Result> {
  const { client } = await requireCurator();
  const { data, error } = await client.functions.invoke("draft-ingredient", {
    body: { mode: "vocabulary" },
  });
  return error ? { error: error.message } : { data };
}

export async function autoVerifyCosing(
  ingredientId?: string,
  reference?: string,
): Promise<Result> {
  const { client } = await requireCurator();
  const page = (offset: number) =>
    client
      .from("ingredients")
      .select(
        "id, inci_name, cosing_ref_no, cas_no, ec_no, verified_at, ingredient_sources(source_id)",
      )
      .is("merged_into_id", null)
      .order("id")
      .range(offset, offset + 999);
  const initial = await page(0);
  if (initial.error) return { error: initial.error.message };
  const ingredients = initial.data;
  for (let offset = 1000; ingredients.length === offset; offset += 1000) {
    const next = await page(offset);
    if (next.error) return { error: next.error.message };
    ingredients.push(...next.data);
  }
  const sources: Pick<Source, "id" | "url" | "title">[] = [];
  for (let offset = 0; ; offset += 1000) {
    const next = await client
      .from("sources")
      .select("id, url, title")
      .order("id")
      .range(offset, offset + 999);
    if (next.error) return { error: next.error.message };
    sources.push(...next.data);
    if (next.data.length < 1000) break;
  }
  const audit: Audit[] = [];
  for (let offset = 0; ; offset += 1000) {
    const next = await client
      .from("audit_log")
      .select("*")
      .eq("entity_type", "cosing_lookup")
      .order("id")
      .range(offset, offset + 999);
    if (next.error) return { error: next.error.message };
    audit.push(...(next.data as Audit[]));
    if (next.data.length < 1000) break;
  }
  const canonicalNames = new Map<string, Set<string>>();
  for (const ingredient of ingredients) {
    const name = normalizeIngredientQuery(ingredient.inci_name);
    const owners = canonicalNames.get(name) ?? new Set<string>();
    owners.add(ingredient.id);
    canonicalNames.set(name, owners);
  }
  if (
    ingredientId &&
    !ingredients.some((i) => i.id === ingredientId && !i.verified_at)
  )
    return { error: "Unverified active ingredient not found" };
  let verified = 0;
  const failures: string[] = [];
  for (const ingredient of ingredients ?? []) {
    if (
      ingredient.verified_at ||
      (ingredientId && ingredient.id !== ingredientId)
    )
      continue;
    const supplied = ingredientId ? reference?.trim() : null;
    const ref =
      (supplied && (cosingRefFromText(supplied) ?? supplied)) ||
      ingredientCosingRef(ingredient, {
        sources,
        ingredient_sources: ingredient.ingredient_sources.map((link) => ({
          ingredient_id: ingredient.id,
          source_id: link.source_id,
        })),
        audit_log: audit,
      });
    try {
      const { resolvedFromSubstanceRef, ...record } = ref
        ? await fetchCosingRecord(ref)
        : await searchCosingByName(ingredient.inci_name);
      const currentName = normalizeIngredientQuery(ingredient.inci_name);
      const matchesCanonical =
        normalizeIngredientQuery(record.inciName) === currentName;
      const strippedName = stripParentheticalAliases(ingredient.inci_name);
      const matchesParenthetical =
        strippedName !== ingredient.inci_name.trim() &&
        normalizeIngredientQuery(strippedName) ===
          normalizeIngredientQuery(record.inciName);
      if (
        !matchesCanonical &&
        !matchesParenthetical &&
        !(
          resolvedFromSubstanceRef &&
          record.otherNames.some(
            (name) => normalizeIngredientQuery(name) === currentName,
          )
        )
      )
        throw new Error("CosIng INCI name does not match");
      const replaceSubstanceRef = Boolean(
        resolvedFromSubstanceRef &&
        ingredient.cosing_ref_no?.trim() === resolvedFromSubstanceRef &&
        resolvedFromSubstanceRef !== record.substanceId,
      );
      if (!matchesCanonical || replaceSubstanceRef) {
        const { error: updateError } = await client.rpc("update_ingredient", {
          p_id: ingredient.id,
          p_inci_name: matchesCanonical ? ingredient.inci_name : record.inciName,
          p_cosing_ref_no: replaceSubstanceRef
            ? record.substanceId
            : ingredient.cosing_ref_no,
          p_cas_no: ingredient.cas_no,
          p_ec_no: ingredient.ec_no,
        });
        if (updateError) throw new Error(updateError.message);
      }
      if (!matchesCanonical && matchesParenthetical) {
        record.otherNames = [
          ...new Set([...record.otherNames, ingredient.inci_name.trim()]),
        ].filter(
          (name) =>
            normalizeIngredientQuery(name) !==
            normalizeIngredientQuery(record.inciName),
        );
      }
      record.otherNames = record.otherNames.filter(
        (name) =>
          ![...(canonicalNames.get(normalizeIngredientQuery(name)) ?? [])].some(
            (id) => id !== ingredient.id,
          ),
      );
      const { error: applyError } = await client.rpc(
        "apply_cosing_verification",
        { p_id: ingredient.id, p_record: record },
      );
      if (applyError) throw new Error(applyError.message);
      verified++;
    } catch (error) {
      failures.push(
        `${ingredient.inci_name}: ${error instanceof Error ? error.message : "CosIng lookup failed"}`,
      );
    }
  }
  revalidatePath("/", "layout");
  return failures.length
    ? { error: `${verified} verified. ${failures.join("; ")}` }
    : { message: `${verified} ingredient(s) verified with CosIng` };
}

export async function approveSubmissionDraft(
  id: string,
  batch: DraftBatch,
): Promise<Result> {
  const result = await persistSubmissionDraft(id, batch, true);
  if (!result.error) revalidatePath("/", "layout");
  return result;
}

export async function renameIngredient(
  id: string,
  inciName: string,
  savePreviousAsAlias: boolean,
): Promise<Result> {
  const { client } = await requireCurator();
  const next = inciName.trim();
  if (!next) return { error: "INCI name is required" };
  const current = await client
    .from("ingredients")
    .select("inci_name, cosing_ref_no, cas_no, ec_no")
    .eq("id", id)
    .maybeSingle();
  if (current.error) return { error: current.error.message };
  if (!current.data) return { error: "Ingredient not found" };
  const previous: string = current.data.inci_name;
  if (next === previous.trim()) return { message: "INCI name unchanged" };
  const updated = await client.rpc("update_ingredient", {
    p_id: id,
    p_inci_name: next,
    p_cosing_ref_no: current.data.cosing_ref_no,
    p_cas_no: current.data.cas_no,
    p_ec_no: current.data.ec_no,
  });
  if (updated.error) return { error: updated.error.message };
  const aliasNote = savePreviousAsAlias
    ? await savePreviousNameAsAlias(client, id, previous, next)
    : "";
  revalidatePath("/", "layout");
  return { message: `Renamed to ${next}.${aliasNote}` };
}
async function savePreviousNameAsAlias(
  client: Awaited<ReturnType<typeof requireCurator>>["client"],
  id: string,
  previous: string,
  next: string,
): Promise<string> {
  const normalized = normalizeIngredientQuery(previous);
  if (!normalized || normalized === normalizeIngredientQuery(next)) return "";
  const owners = new Set<string>();
  let alreadyAlias = false;
  for (let offset = 0; ; offset += 1000) {
    const page = await client
      .from("ingredient_aliases")
      .select("ingredient_id, alias_normalized")
      .eq("alias_normalized", normalized)
      .order("id")
      .range(offset, offset + 999);
    if (page.error)
      return ` Could not save "${previous}" as an alias: ${page.error.message}`;
    for (const row of page.data) {
      if (row.ingredient_id === id) alreadyAlias = true;
      else owners.add(row.ingredient_id);
    }
    if (page.data.length < 1000) break;
  }
  for (let offset = 0; ; offset += 1000) {
    const page = await client
      .from("ingredients")
      .select("id, inci_name")
      .neq("id", id)
      .is("merged_into_id", null)
      .order("id")
      .range(offset, offset + 999);
    if (page.error)
      return ` Could not save "${previous}" as an alias: ${page.error.message}`;
    for (const row of page.data)
      if (normalizeIngredientQuery(row.inci_name) === normalized)
        owners.add(row.id);
    if (page.data.length < 1000) break;
  }
  if (owners.size)
    return ` Did not save "${previous}" as an alias because another ingredient already uses that name.`;
  if (alreadyAlias) return ` "${previous}" was already an alias.`;
  const added = await client.rpc("add_ingredient_alias", {
    p_ingredient_id: id,
    p_alias: previous,
  });
  if (added.error)
    return ` Could not save "${previous}" as an alias: ${added.error.message}`;
  return ` Saved "${previous}" as an alias.`;
}
