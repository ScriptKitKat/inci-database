"use server";

import { revalidatePath } from "next/cache";
import { requireCuratorSession } from "@/lib/auth";
import { serviceClient } from "@/lib/supabase";
import { validCuratorReason, type CleanupPreview, type CleanupRequest } from "@/lib/curator-cleanup";

export async function previewCleanupAction(request: CleanupRequest): Promise<{ ok: true; preview: CleanupPreview } | { ok: false; error: string }> {
  await requireCuratorSession();
  const rpc = request.kind === "function" ? "preview_ingredient_function" : request.kind === "ingredientMerge" ? "preview_ingredient_merge" : "preview_brand_merge";
  const fields = request.kind === "function" ? { p_source: request.source, p_operation: request.operation, p_target: ["rename", "merge"].includes(request.operation) ? request.target.trim() : null } : { p_source: request.source, p_target: request.target };
  const { data, error } = await serviceClient().rpc(rpc, fields);
  return error ? { ok: false, error: error.message } : { ok: true, preview: data as CleanupPreview };
}

function refreshCleanup() {
  for (const path of ["/", "/ingredients", "/functions", "/brands", "/products", "/products/recent"]) revalidatePath(path);
  revalidatePath("/ingredients/[id]", "page");
  revalidatePath("/products/recent/[id]", "page");
}

export async function applyCleanupAction(request: CleanupRequest, reason: string, confirmed: boolean, expected: CleanupPreview | null): Promise<{ ok: boolean; error?: string }> {
  const session = await requireCuratorSession();
  if (!validCuratorReason(reason)) return { ok: false, error: "Enter at least 10 characters." };
  if (!confirmed || !expected || expected.errors.length) return { ok: false, error: "Preview and confirm a valid change first." };
  const rpc = request.kind === "function" ? `${request.operation}_ingredient_function` : request.kind === "ingredientMerge" ? "merge_ingredients" : "merge_brands";
  const fields = request.kind === "function" ? { p_source: request.source, ...(["rename", "merge"].includes(request.operation) ? { p_target: request.target.trim() } : {}) } : { p_source: request.source, p_target: request.target };
  const { error } = await serviceClient().rpc(rpc, { ...fields, p_actor: session.displayName, p_reason: reason.trim(), p_expected: expected });
  if (error) return { ok: false, error: error.message };
  refreshCleanup();
  return { ok: true };
}

export async function updateBrandAction(id: string, name: string, slug: string, reason: string, confirmed: boolean): Promise<{ ok: boolean; error?: string }> {
  const session = await requireCuratorSession();
  if (!validCuratorReason(reason)) return { ok: false, error: "Enter at least 10 characters." };
  if (!confirmed) return { ok: false, error: "Confirm the brand edit first." };
  const { error } = await serviceClient().rpc("update_brand", { p_id: id, p_name: name.trim(), p_slug: slug.trim(), p_actor: session.displayName, p_reason: reason.trim() });
  if (error) return { ok: false, error: error.message };
  refreshCleanup();
  return { ok: true };
}

export async function searchMergeIngredientsAction(source: string, query: string): Promise<{ ok: true; ingredients: { id: string; inci_name: string }[] } | { ok: false; error: string }> {
  await requireCuratorSession();
  const q = query.replace(/[^\p{L}\p{N} -]/gu, " ").trim();
  if (q.length < 2) return { ok: true, ingredients: [] };
  const { data, error } = await serviceClient().from("ingredients").select("id, inci_name").eq("retired", false).neq("id", source).ilike("inci_name", `%${q}%`).order("inci_name").limit(25);
  return error ? { ok: false, error: error.message } : { ok: true, ingredients: data || [] };
}
