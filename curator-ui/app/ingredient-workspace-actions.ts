"use server";

import { revalidatePath } from "next/cache";
import { requireCuratorSession } from "@/lib/auth";
import { serviceClient } from "@/lib/supabase";
import type { IngredientRating } from "@/lib/ingredient-rating";
import type { IngredientTagSource } from "@/lib/types";

export type IngredientEdit =
  | { kind: "retire" | "restore"; reason: string }
  | { kind: "information"; rating: IngredientRating | null; functions: string[] }
  | { kind: "writeup"; quickFacts: string[]; summary: string; details: string }
  | { kind: "rename"; name: string; slug: string; keepPreviousName?: boolean }
  | { kind: "addAlias"; alias: string; aliasType: string; language: string }
  | { kind: "removeAlias"; alias: string; language: string }
  | { kind: "upsertTag"; tag: string; source: IngredientTagSource }
  | { kind: "publishTag" | "unpublishTag" | "removeTag"; tag: string };

const tagRpcs = { publishTag: "publish_ingredient_tag", unpublishTag: "unpublish_ingredient_tag", removeTag: "remove_ingredient_tag" } as const;

export async function editIngredientAction(id: string, edit: IngredientEdit): Promise<{ ok: boolean; error?: string }> {
  const session = await requireCuratorSession();
  if ((edit.kind === "retire" || edit.kind === "restore") && edit.reason.trim().length < 10) return { ok: false, error: "Enter at least 10 characters." };
  const client = serviceClient();
  if (edit.kind === "rename" && typeof edit.keepPreviousName !== "boolean") {
    const { data, error } = await client.from("ingredients").select("inci_name").eq("id", id).single();
    if (error) return { ok: false, error: error.message };
    if (data.inci_name !== edit.name.trim()) return { ok: false, error: "Choose whether to keep the previous INCI name as an alias." };
  }
  const base = { p_id: id, p_actor: session.displayName };
  const request = edit.kind === "information" ? { rpc: "update_ingredient_information", fields: { p_rating: edit.rating, p_functions: edit.functions } }
    : edit.kind === "writeup" ? { rpc: "update_ingredient_writeup", fields: { p_quick_facts: edit.quickFacts, p_summary: edit.summary, p_details: edit.details } }
    : edit.kind === "rename" ? { rpc: "rename_ingredient", fields: { p_inci_name: edit.name.trim(), p_slug: edit.slug.trim() || null, p_keep_previous_name: edit.keepPreviousName ?? null } }
    : edit.kind === "addAlias" ? { rpc: "add_ingredient_alias", fields: { p_alias: edit.alias.trim(), p_alias_type: edit.aliasType, p_language: edit.language.trim() || "en" } }
    : edit.kind === "removeAlias" ? { rpc: "remove_ingredient_alias", fields: { p_alias: edit.alias, p_language: edit.language } }
    : edit.kind === "upsertTag" ? { rpc: "upsert_ingredient_tag", fields: { p_tag: edit.tag, p_source: edit.source } }
    : "tag" in edit ? { rpc: tagRpcs[edit.kind], fields: { p_tag: edit.tag } }
    : { rpc: `${edit.kind}_ingredient`, fields: { p_reason: edit.reason.trim() } };
  const { error } = await client.rpc(request.rpc, { ...base, ...request.fields });
  if (error) return { ok: false, error: error.message };
  revalidatePath("/");
  revalidatePath("/ingredients");
  revalidatePath(`/ingredients/${id}`);
  revalidatePath("/products");
  revalidatePath("/products/recent");
  revalidatePath("/products/recent/[id]", "page");
  return { ok: true };
}
