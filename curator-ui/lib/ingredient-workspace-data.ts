import "server-only";
import { notFound } from "next/navigation";
import { requireCuratorSession } from "@/lib/auth";
import { serviceClient } from "@/lib/supabase";
import { productPage } from "@/lib/product-source";
import { historyColumns, withUndoPlans } from "@/lib/history-data";
import type { IngredientTag, IngredientTagCatalogEntry, IngredientWorkspace } from "@/lib/types";

export async function getIngredients(pageValue: unknown = 1, search: unknown = "", stateValue: unknown = "all") {
  await requireCuratorSession();
  const page = productPage(pageValue);
  const q = (typeof search === "string" ? search : "").replace(/[^\p{L}\p{N} -]/gu, " ").replace(/\s+/g, " ").trim();
  const state = stateValue === "active" || stateValue === "retired" ? stateValue : "all";
  let query = serviceClient().from("ingredients").select("id, inci_name, retired, ingredient_information!ingredient_id(rating), product_ingredients(count)", { count: "exact" });
  if (q) query = query.ilike("inci_name", `%${q}%`);
  if (state !== "all") query = query.eq("retired", state === "retired");
  const { data, error, count } = await query.order("inci_name").order("id").range((page - 1) * 50, page * 50 - 1)
    .returns<{ id: string; inci_name: string; retired: boolean; ingredient_information: { rating: string | null } | null; product_ingredients: { count: number }[] }[]>();
  if (error) throw error;
  return { ingredients: data || [], page, q, state, hasNextPage: page * 50 < (count || 0) };
}

export async function getIngredientWorkspace(id: string): Promise<IngredientWorkspace> {
  await requireCuratorSession();
  const db = serviceClient();
  const ingredient = await db.from("ingredients").select("id, inci_name, slug, retired, retired_reason, retired_at").eq("id", id).maybeSingle();
  if (ingredient.error) throw ingredient.error;
  if (!ingredient.data) notFound();
  const [aliases, usage, tags, tagCatalog, history] = await Promise.all([
    db.from("ingredient_aliases").select("alias, alias_type, language").eq("ingredient_id", id).order("alias").order("language"),
    db.from("product_ingredients").select("products!inner(id, name, published)").eq("ingredient_id", id)
      .returns<{ products: { id: string; name: string; published: boolean } }[]>(),
    db.from("ingredient_tags").select("tag, source, origin, review_status, reviewed_by, reviewed_at, review_note").eq("ingredient_id", id).order("tag").returns<IngredientTag[]>(),
    db.from("ingredient_tag_catalog").select("slug, label, kind, active").order("sort_order").order("slug").returns<IngredientTagCatalogEntry[]>(),
    db.from("curator_audit").select(historyColumns).eq("entity_type", "ingredient").eq("entity_id", id).order("seq", { ascending: false }),
  ]);
  for (const result of [aliases, usage, tags, tagCatalog, history]) if (result.error) throw result.error;
  const products = [...new Map((usage.data || []).map((row) => [row.products.id, row.products])).values()].sort((a, b) => a.name.localeCompare(b.name));
  return { ingredient: ingredient.data, aliases: aliases.data || [], products, tags: tags.data || [], tagCatalog: tagCatalog.data || [], history: await withUndoPlans(history.data || []) };
}
