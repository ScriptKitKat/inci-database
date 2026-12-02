import "server-only";
import { requireCuratorSession } from "@/lib/auth";
import { serviceClient } from "@/lib/supabase";
import type { CatalogBrand, CatalogFunction } from "@/lib/curator-cleanup";
import { historyColumns, withUndoPlans } from "@/lib/history-data";

export async function getCleanupCatalog(kind: "brand" | "ingredient_function") {
  await requireCuratorSession();
  const db = serviceClient();
  const result = await db.from("curator_audit").select(`entity_id, ${historyColumns}`).eq("entity_type", kind).order("seq", { ascending: false });
  if (result.error) throw result.error;
  const history = await withUndoPlans(result.data || []);
  if (kind === "brand") {
    const brandRows = await db.from("brands").select("id, name, slug, retired, merged_into_id, products(count)").order("name");
    if (brandRows.error) throw brandRows.error;
    const brands: CatalogBrand[] = (brandRows.data || []).map((b) => ({ ...b, usage: b.products[0]?.count || 0 }));
    return { brands, functions: [] as CatalogFunction[], history };
  }
  const { data, error } = await db.rpc("curator_function_catalog");
  if (error) throw error;
  const functions = (data || []) as CatalogFunction[];
  return { functions, brands: [] as CatalogBrand[], history };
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
