import "server-only";
import { requireCuratorSession } from "@/lib/auth";
import { serviceClient } from "@/lib/supabase";
import type { CatalogBrand, CatalogFunction } from "@/lib/curator-cleanup";
import type { ProductAudit } from "@/lib/types";

export async function getCleanupCatalog(kind: "brand" | "ingredient_function") {
  await requireCuratorSession();
  const db = serviceClient();
  const history = await db.from("curator_audit").select("id, entity_id, action, actor, before, after, reason, created_at").eq("entity_type", kind).order("created_at", { ascending: false }).order("id", { ascending: false });
  if (history.error) throw history.error;
  if (kind === "brand") {
    const result = await db.from("brands").select("id, name, slug, retired, merged_into_id, products(count)").order("name");
    if (result.error) throw result.error;
    const brands: CatalogBrand[] = (result.data || []).map((b) => ({ ...b, usage: b.products[0]?.count || 0 }));
    return { brands, functions: [] as CatalogFunction[], history: (history.data || []) as (ProductAudit & { entity_id: string })[] };
  }
  const { data, error } = await db.rpc("curator_function_catalog");
  if (error) throw error;
  const functions = (data || []) as CatalogFunction[];
  return { functions, brands: [] as CatalogBrand[], history: (history.data || []) as (ProductAudit & { entity_id: string })[] };
}

export async function getMergedIngredient(id: string) {
  await requireCuratorSession();
  const db = serviceClient();
  const source = await db.from("ingredients").select("merged_into_id").eq("id", id).single();
  if (source.error) throw source.error;
  if (!source.data.merged_into_id) return null;
  const target = await db.from("ingredients").select("id, inci_name").eq("id", source.data.merged_into_id).single();
  if (target.error) throw target.error;
  return target.data as { id: string; inci_name: string };
}
