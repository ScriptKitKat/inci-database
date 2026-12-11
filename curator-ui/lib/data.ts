import "server-only";
import { notFound } from "next/navigation";
import { requireCuratorSession } from "@/lib/auth";
import { domainMatches, sourceHostname } from "@/lib/domains";
import { historyColumns, withUndoPlans } from "@/lib/history-data";
import { serviceClient } from "@/lib/supabase";
import { classifyProductSource, productPage, type ProductSource } from "@/lib/product-source";
import type { Brand, HistoryEntry, RecentlyAddedProduct, RecentlyAddedProductDetail, DetailData, IngredientReviewDetail, SubmissionPhoto, SubmissionToken } from "@/lib/types";

const SUBMISSION_PHOTO_BUCKET = "product-submission-photos";
const SUBMISSION_PHOTO_URL_SECONDS = 600;

export async function getQueue() {
  await requireCuratorSession();
  const db = serviceClient();
  const { data: submissions, error } = await db
    .from("product_submissions")
    .select("id, brand_name, product_name, created_at, verification, source")
    .eq("status", "pending_human")
    .order("created_at");
  if (error) throw error;
  const ids = (submissions || []).map((row) => row.id);
  if (!ids.length) return [];
  const [{ data: tokens }, { data: audits }] = await Promise.all([
    db.from("submission_tokens").select("submission_id, resolution").in("submission_id", ids),
    db
      .from("submission_audit")
      .select("submission_id, payload, created_at")
      .in("submission_id", ids)
      .order("created_at", { ascending: false }),
  ]);
  return (submissions || []).map((row) => ({
    ...row,
    trigger:
      (audits || []).find(
        (audit) => audit.submission_id === row.id && (audit.payload as { trigger?: string })?.trigger,
      )?.payload?.trigger || (row.verification as { verdict?: string })?.verdict || null,
    unresolved: (tokens || []).filter(
      (token) =>
        token.submission_id === row.id &&
        ["unresolved", "pending_human"].includes(token.resolution),
    ).length,
  }));
}

export async function getSubmissionDetail(id: string): Promise<DetailData> {
  await requireCuratorSession();
  const db = serviceClient();
  const [{ data: submission }, { data: rawTokens }, { data: audits }] = await Promise.all([
    db.from("product_submissions").select("*").eq("id", id).maybeSingle(),
    db.from("submission_tokens").select("*").eq("submission_id", id).order("position"),
    db
      .from("submission_audit")
      .select("action, payload, created_at")
      .eq("submission_id", id)
      .order("created_at", { ascending: false }),
  ]);
  if (!submission) notFound();
  const ingredientIds = [...new Set((rawTokens || []).map((t) => t.matched_ingredient_id).filter(Boolean))];
  const { data: ingredients } = ingredientIds.length
    ? await db.from("ingredients").select("id, inci_name").in("id", ingredientIds)
    : { data: [] as { id: string; inci_name: string }[] };
  const tokens: SubmissionToken[] = (rawTokens || []).map((token) => ({
    ...token,
    matched_name: ingredients?.find((ingredient) => ingredient.id === token.matched_ingredient_id)?.inci_name,
    escalation:
      (audits || []).find(
        (audit) => audit.payload?.token_id === token.id && audit.payload?.trigger,
      )?.payload?.trigger || null,
  }));
  const verification = submission.verification as Record<string, unknown>;
  const sourceHost =
    verification.verdict === "untrusted_source" ? sourceHostname(verification.source_url) : null;
  let approvedSourceDomain = null;
  if (sourceHost) {
    const { data: domains, error } = await db
      .from("brand_product_domains")
      .select("domain")
      .eq("normalized_brand_name", submission.brand_name.trim().toUpperCase());
    if (error) throw error;
    approvedSourceDomain =
      (domains || []).find((row) => domainMatches(sourceHost, row.domain))?.domain || null;
  }
  const similar = (verification.similar_product || verification.existing_product) as
    | { product_id?: string }
    | undefined;
  let similarProduct = null;
  if (similar?.product_id) {
    const { data } = await db
      .from("products")
      .select("id, name, brands(name)")
      .eq("id", similar.product_id)
      .maybeSingle();
    if (data) {
      const brand = data.brands as unknown as { name?: string } | null;
      similarProduct = { id: data.id, name: data.name, brand: brand?.name || "Unknown brand" };
    }
  }
  const trigger =
    (audits || []).find((audit) => audit.payload?.trigger)?.payload?.trigger ||
    (verification.verdict as string | undefined) ||
    null;
  return { submission, tokens, trigger, approvedSourceDomain, similarProduct } as DetailData;
}

export async function getSubmissionPhotos(
  submission: Pick<DetailData["submission"], "label_photo_path" | "front_photo_path">,
): Promise<SubmissionPhoto[]> {
  await requireCuratorSession();
  const photos = [
    { label: "Ingredient label", path: submission.label_photo_path },
    { label: "Front of pack", path: submission.front_photo_path },
  ].filter((photo): photo is { label: string; path: string } => Boolean(photo.path));
  if (!photos.length) return [];
  const bucket = serviceClient().storage.from(SUBMISSION_PHOTO_BUCKET);
  return Promise.all(
    photos.map(async ({ label, path }) => {
      const { data, error } = await bucket.createSignedUrl(path, SUBMISSION_PHOTO_URL_SECONDS);
      return { label, url: error ? null : data.signedUrl };
    }),
  );
}

export async function getIngredientReviewQueue() {
  await requireCuratorSession();
  const { data, error } = await serviceClient()
    .from("ingredient_enrichment_queue")
    .select("ingredient_id, review_reason, ingredients(inci_name)")
    .eq("status", "pending_human")
    .order("created_at");
  if (error) throw error;
  return (data || []).map((row) => ({
    ingredientId: row.ingredient_id as string,
    name: (row.ingredients as unknown as { inci_name: string } | null)?.inci_name || "Unknown ingredient",
    reason: row.review_reason as string | null,
  }));
}

export async function getIngredientReviewDetail(id: string): Promise<IngredientReviewDetail> {
  await requireCuratorSession();
  const db = serviceClient();
  const [ingredient, queue, information, writeup, catalog] = await Promise.all([
    db.from("ingredients").select("id, inci_name").eq("id", id).maybeSingle(),
    db.from("ingredient_enrichment_queue").select("review_reason, proposal").eq("ingredient_id", id).eq("status", "pending_human").maybeSingle(),
    db.from("ingredient_information").select("*").eq("ingredient_id", id).maybeSingle(),
    db.from("ingredient_writeups").select("quick_facts, summary, details, editorial_metadata").eq("ingredient_id", id).maybeSingle(),
    db.rpc("ingredient_function_catalog"),
  ]);
  for (const result of [ingredient, queue, information, writeup, catalog]) {
    if (result.error) throw result.error;
  }
  if (!ingredient.data) notFound();
  return {
    ingredient: ingredient.data,
    pendingReview: Boolean(queue.data),
    reason: queue.data?.review_reason || null,
    proposal: queue.data?.proposal || null,
    information: information.data,
    writeup: writeup.data,
    allowedFunctions: catalog.data,
  };
}

type ProductRecord = {
  published: boolean;
  id: string;
  name: string;
  created_at: string;
  brands: { name: string } | null;
};

type ProductDetailRecord = ProductRecord & {
  brand_id: string;
  short_description: string | null;
};

type OriginRecord = {
  id: string;
  brand_name: string;
  raw_ingredient_text: string | null;
};

async function approvalSources(db: ReturnType<typeof serviceClient>, ids: string[]) {
  if (!ids.length) return new Map<string, ProductSource>();
  const { data, error } = await db.from("submission_audit")
    .select("submission_id, actor")
    .in("submission_id", ids).eq("action", "approve")
    .order("created_at", { ascending: false }).order("id", { ascending: false });
  if (error) throw error;
  const sources = new Map<string, ProductSource>();
  for (const audit of data || []) {
    if (!sources.has(audit.submission_id)) sources.set(audit.submission_id, classifyProductSource(audit.actor));
  }
  return sources;
}

export async function getRecentlyAddedProducts(pageValue: unknown = 1) {
  await requireCuratorSession();
  const db = serviceClient();
  const page = productPage(pageValue);
  const { data, error, count } = await db.from("products")
    .select("id, name, published, created_at, brands(name), product_ingredients(count), product_submissions!inner(id, brand_name)", { count: "exact" })
    .eq("product_submissions.status", "approved")
    .not("product_submissions.product_id", "is", null)
    .order("created_at", { ascending: false }).order("id", { ascending: false })
    .order("processed_at", { referencedTable: "product_submissions", ascending: false, nullsFirst: false })
    .order("id", { referencedTable: "product_submissions", ascending: false })
    .range((page - 1) * 50, page * 50 - 1)
    .returns<(ProductRecord & { product_ingredients: { count: number }[]; product_submissions: OriginRecord[] })[]>();
  if (error) throw error;
  const sources = await approvalSources(db, (data || []).flatMap((row) => row.product_submissions.map((submission) => submission.id)));
  const products: RecentlyAddedProduct[] = (data || []).map((row) => {
    const submission = row.product_submissions[0];
    return {
      id: row.id, published: row.published, name: row.name, brand: row.brands?.name || submission?.brand_name || "Unknown brand",
      addedAt: row.created_at, ingredientCount: row.product_ingredients[0]?.count || 0,
      source: sources.get(submission?.id) || "Unknown", submissionId: submission?.id || null,
    };
  });
  return { products, page, hasNextPage: page * 50 < (count || 0) };
}

export async function getRecentlyAddedProductDetail(id: string): Promise<RecentlyAddedProductDetail> {
  await requireCuratorSession();
  const db = serviceClient();
  const product = await db.from("products").select("id, name, published, created_at, brand_id, short_description, brands(name)")
    .eq("id", id).maybeSingle<ProductDetailRecord>();
  if (product.error) throw product.error;
  if (!product.data) notFound();
  const [origin, ingredients] = await Promise.all([
    db.from("product_submissions").select("id, brand_name, raw_ingredient_text")
      .eq("status", "approved").eq("product_id", id)
      .order("processed_at", { ascending: false, nullsFirst: false }).order("id", { ascending: false })
      .limit(1).maybeSingle<OriginRecord>(),
    db.from("product_ingredients").select("id, ingredient_id, position, ingredients(inci_name, ingredient_information!ingredient_id(rating, functions))")
      .eq("product_id", id).order("position")
      .returns<{ id: string; ingredient_id: string; position: number; ingredients: { inci_name: string; ingredient_information: { rating: string | null; functions: string[] | null } | null } | null }[]>(),
  ]);
  if (origin.error) throw origin.error;
  if (ingredients.error) throw ingredients.error;
  const sources = await approvalSources(db, origin.data ? [origin.data.id] : []);
  const row = product.data;
  return {
    id: row.id, published: row.published, name: row.name, brand: row.brands?.name || origin.data?.brand_name || "Unknown brand",
    addedAt: row.created_at, ingredientCount: ingredients.data?.length || 0,
    source: sources.get(origin.data?.id || "") || "Unknown", submissionId: origin.data?.id || null,
    brandId: row.brand_id, shortDescription: row.short_description, rawIngredientText: origin.data?.raw_ingredient_text || null,
    ingredients: (ingredients.data || []).map((entry) => ({
      id: entry.id, ingredientId: entry.ingredient_id, position: entry.position, name: entry.ingredients?.inci_name || "Unknown ingredient",
      rating: entry.ingredients?.ingredient_information?.rating || null,
      functions: entry.ingredients?.ingredient_information?.functions || null,
    })),
  };
}

export async function getProducts(pageValue: unknown = 1, search: unknown = "", publicationValue: unknown = "all") {
  await requireCuratorSession();
  const db = serviceClient();
  const page = productPage(pageValue);
  const q = (typeof search === "string" ? search : "").replace(/[^\p{L}\p{N} -]/gu, " ").replace(/\s+/g, " ").trim();
  const publication = publicationValue === "published" || publicationValue === "pulled-back" ? publicationValue : "all";
  let query = db.from("products").select("id, name, published, created_at, brands(name)", { count: "exact" });
  if (q) {
    const { data: brands, error } = await db.from("brands").select("id").ilike("name", `%${q}%`);
    if (error) throw error;
    const ids = (brands || []).map((brand) => brand.id);
    query = query.or(`name.ilike.%${q}%${ids.length ? `,brand_id.in.(${ids.join(",")})` : ""}`);
  }
  if (publication !== "all") query = query.eq("published", publication === "published");
  const { data, error, count } = await query.order("created_at", { ascending: false }).order("id", { ascending: false })
    .range((page - 1) * 50, page * 50 - 1).returns<ProductRecord[]>();
  if (error) throw error;
  return {
    products: (data || []).map((row) => ({ id: row.id, name: row.name, published: row.published, brand: row.brands?.name || "Unknown brand", addedAt: row.created_at })),
    page, q, publication, hasNextPage: page * 50 < (count || 0),
  };
}

export async function getProductBrands(): Promise<Brand[]> {
  await requireCuratorSession();
  const { data, error } = await serviceClient().from("brands").select("id, name").eq("retired", false).order("name");
  if (error) throw error;
  return data || [];
}

export async function getProductHistory(id: string): Promise<HistoryEntry[]> {
  await requireCuratorSession();
  const { data, error } = await serviceClient().from("curator_audit").select(historyColumns)
    .eq("entity_type", "product").eq("entity_id", id).order("seq", { ascending: false });
  if (error) throw error;
  return withUndoPlans(data || []);
}
