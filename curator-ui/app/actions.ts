"use server";

import { headers } from "next/headers";
import { redirect } from "next/navigation";
import { revalidatePath } from "next/cache";
import {
  clearCuratorSession,
  normalizeReviewerName,
  requireCuratorSession,
  setCuratorSession,
  verifyPassword,
} from "@/lib/auth";
import { sourceHostname } from "@/lib/domains";
import { remoteIngredientClient, serviceClient } from "@/lib/supabase";

import type { IngredientReviewFields } from "@/lib/types";

type Result = {
  ok: boolean;
  error?: string;
  result?: string;
  productId?: string;
  ingredientId?: string;
  ingredientName?: string;
};
const failures = new Map<string, { count: number; resetAt: number }>();

export async function loginAction(_: Result, formData: FormData): Promise<Result> {
  const name = String(formData.get("name") || "");
  const password = String(formData.get("password") || "");
  const ip = (await headers()).get("x-forwarded-for")?.split(",")[0] || "local";
  const now = Date.now();
  const attempt = failures.get(ip);
  if (attempt && attempt.resetAt > now && attempt.count >= 5) {
    return { ok: false, error: "Too many attempts. Try again in a few minutes." };
  }
  const { data: reviewer } = await serviceClient()
    .from("curator_reviewers")
    .select("id, display_name, active")
    .eq("normalized_name", normalizeReviewerName(name))
    .maybeSingle();
  if (!reviewer?.active || !verifyPassword(password)) {
    failures.set(ip, {
      count: attempt && attempt.resetAt > now ? attempt.count + 1 : 1,
      resetAt: now + 5 * 60 * 1000,
    });
    return { ok: false, error: "Invalid reviewer name or password" };
  }
  failures.delete(ip);
  await setCuratorSession(reviewer.id, reviewer.display_name);
  redirect("/");
}

export async function logoutAction() {
  await clearCuratorSession();
  redirect("/login");
}

export async function resolveTokenAction(input: {
  tokenId: string;
  submissionId: string;
  resolution: "matched" | "new_ingredient" | "junk";
  ingredientId?: string;
  canonicalName?: string;
}): Promise<Result> {
  const session = await requireCuratorSession();
  const db = serviceClient();
  let ingredientId = input.ingredientId;
  let ingredientName: string | undefined;

  if (input.resolution === "matched") {
    if (!ingredientId) return { ok: false, error: "Choose an existing ingredient first." };
    const { data: remoteIngredient, error: remoteError } = await remoteIngredientClient()
      .from("ingredients")
      .select("id, inci_name, slug, normalized_name")
      .eq("id", ingredientId)
      .maybeSingle();
    if (remoteError || !remoteIngredient) {
      return { ok: false, error: remoteError?.message || "The selected ingredient no longer exists." };
    }

    const { data: syncedIngredientId, error: syncError } = await db.rpc(
      "sync_remote_catalog_ingredient",
      {
        p_id: remoteIngredient.id,
        p_inci_name: remoteIngredient.inci_name,
        p_slug: remoteIngredient.slug,
      },
    );
    if (syncError || !syncedIngredientId) {
      return { ok: false, error: syncError?.message || "Could not link the catalog ingredient." };
    }
    ingredientId = String(syncedIngredientId);
    ingredientName = remoteIngredient.inci_name;
  }

  const { error } = await db.rpc("resolve_submission_token", {
    p_token_id: input.tokenId,
    p_resolution: input.resolution,
    p_ingredient_id: ingredientId || null,
    p_canonical_name: input.canonicalName || null,
    p_actor: session.displayName,
  });
  if (error) return { ok: false, error: error.message };
  revalidatePath(`/submissions/${input.submissionId}`);
  return { ok: true, ingredientId, ingredientName };
}

export async function approveSubmissionAction(id: string): Promise<Result> {
  const session = await requireCuratorSession();
  const { data, error } = await serviceClient().rpc("apply_product_submission", {
    p_id: id,
    p_actor: session.displayName,
  });
  if (error) return { ok: false, error: error.message };
  if (String(data) === "duplicate") {
    const { data: submission } = await serviceClient()
      .from("product_submissions")
      .select("product_id")
      .eq("id", id)
      .single();
    return { ok: true, result: "duplicate", productId: submission?.product_id || undefined };
  }
  revalidatePath("/");
  revalidatePath(`/submissions/${id}`);
  return { ok: true, result: String(data) };
}

export async function approveProductSourceDomainAction(id: string): Promise<Result> {
  const session = await requireCuratorSession();
  const db = serviceClient();
  const { data: submission, error: submissionError } = await db
    .from("product_submissions")
    .select("brand_name, status, verification")
    .eq("id", id)
    .maybeSingle();
  if (submissionError || !submission) {
    return { ok: false, error: submissionError?.message || "Submission not found." };
  }
  const verification = submission.verification as Record<string, unknown>;
  if (submission.status !== "pending_human" || verification.verdict !== "untrusted_source") {
    return { ok: false, error: "This submission is not awaiting an untrusted-source review." };
  }
  const domain = sourceHostname(verification.source_url);
  if (!domain) return { ok: false, error: "The verification source is not a valid HTTPS website." };

  const normalizedBrand = submission.brand_name.trim().toUpperCase();
  if (!normalizedBrand) return { ok: false, error: "The submission has no brand name." };
  const { error } = await db
    .from("brand_product_domains")
    .upsert(
      { normalized_brand_name: normalizedBrand, domain },
      { onConflict: "normalized_brand_name,domain", ignoreDuplicates: true },
    );
  if (error) return { ok: false, error: error.message };

  const { error: auditError } = await db.from("submission_audit").insert({
    submission_id: id,
    action: "approve_product_domain",
    actor: session.displayName,
    payload: { brand_name: submission.brand_name, domain },
  });
  if (auditError) return { ok: false, error: auditError.message };
  revalidatePath(`/submissions/${id}`);
  return { ok: true, result: domain };
}

export async function rejectSubmissionAction(id: string, reason: string): Promise<Result> {
  const session = await requireCuratorSession();
  if (reason.trim().length < 10) return { ok: false, error: "Enter at least 10 characters." };
  const { error } = await serviceClient().rpc("reject_product_submission", {
    p_id: id,
    p_reason: reason.trim(),
    p_actor: session.displayName,
  });
  if (error) return { ok: false, error: error.message };
  revalidatePath("/");
  return { ok: true };
}

export async function publishIngredientReviewAction(
  id: string, fields: IngredientReviewFields,
): Promise<Result> {
  await requireCuratorSession();
  const { error } = await serviceClient().rpc("publish_ingredient_enrichment_review", {
    p_ingredient_id: id,
    p_rating: fields.rating,
    p_functions: fields.functions,
    p_quick_facts: fields.quick_facts,
    p_summary: fields.summary,
    p_details: fields.details,
  });
  if (error) return { ok: false, error: error.message };
  revalidatePath("/");
  revalidatePath(`/ingredients/${id}`);
  redirect("/");
}

export async function retryIngredientReviewAction(id: string): Promise<Result> {
  await requireCuratorSession();
  const { error } = await serviceClient().rpc("retry_ingredient_enrichment", { p_ingredient_id: id });
  if (error) return { ok: false, error: error.message };
  revalidatePath("/");
  revalidatePath(`/ingredients/${id}`);
  redirect("/");
}

export async function skipIngredientReviewAction(id: string): Promise<Result> {
  await requireCuratorSession();
  const { error } = await serviceClient().rpc("skip_ingredient_enrichment", { p_ingredient_id: id });
  if (error) return { ok: false, error: error.message };
  revalidatePath("/");
  revalidatePath(`/ingredients/${id}`);
  redirect("/");
}

export async function unpublishProductAction(id: string, reason: string): Promise<Result> {
  const session = await requireCuratorSession();
  if (reason.trim().length < 10) return { ok: false, error: "Enter at least 10 characters." };
  const { error } = await serviceClient().rpc("unpublish_product", {
    p_product_id: id, p_reason: reason.trim(), p_actor: session.displayName,
  });
  if (error) return { ok: false, error: error.message };
  revalidatePath("/products");
  revalidatePath("/products/recent");
  revalidatePath(`/products/recent/${id}`);
  return { ok: true };
}

export async function reviseProductIngredientsAction(id: string, ingredientIds: string[]): Promise<Result> {
  const session = await requireCuratorSession();
  const { error } = await serviceClient().rpc("revise_product_ingredients", {
    p_product_id: id, p_ingredient_ids: ingredientIds, p_actor: session.displayName,
  });
  if (error) return { ok: false, error: error.message };
  revalidatePath("/products");
  revalidatePath("/products/recent");
  revalidatePath(`/products/recent/${id}`);
  return { ok: true };
}

export async function addIngredientFunctionAction(
  id: string, name: string,
): Promise<{ ok: true; function: string } | { ok: false; error: string }> {
  await requireCuratorSession();
  const { data, error } = await serviceClient().rpc("add_ingredient_function", { p_name: name });
  if (error) return { ok: false, error: error.message };
  if (typeof data !== "string" || !data) return { ok: false, error: "Could not add ingredient function." };
  revalidatePath("/");
  revalidatePath(`/ingredients/${id}`);
  return { ok: true, function: data };
}

export async function republishProductAction(id: string, reason: string): Promise<Result> {
  const session = await requireCuratorSession();
  if (reason.trim().length < 10) return { ok: false, error: "Enter at least 10 characters." };
  const { error } = await serviceClient().rpc("republish_product", {
    p_product_id: id, p_reason: reason.trim(), p_actor: session.displayName,
  });
  if (error) return { ok: false, error: error.message };
  revalidatePath("/products");
  revalidatePath("/products/recent");
  revalidatePath(`/products/recent/${id}`);
  return { ok: true };
}

export async function updateProductDetailsAction(id: string, details: { name: string; brandId: string; shortDescription: string }): Promise<Result> {
  const session = await requireCuratorSession();
  const { error } = await serviceClient().rpc("update_product_details", {
    p_product_id: id, p_name: details.name.trim(), p_brand_id: details.brandId,
    p_short_description: details.shortDescription.trim() || null, p_actor: session.displayName,
  });
  if (error) return { ok: false, error: error.message };
  revalidatePath("/products");
  revalidatePath("/products/recent");
  revalidatePath(`/products/recent/${id}`);
  return { ok: true };
}
