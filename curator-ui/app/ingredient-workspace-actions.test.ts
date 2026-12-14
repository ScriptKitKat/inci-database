import { beforeEach, expect, it, vi } from "vitest";
import { editIngredientAction, type IngredientEdit } from "./ingredient-workspace-actions";

const mocks = vi.hoisted(() => ({ session: vi.fn(), rpc: vi.fn(), client: vi.fn(), revalidate: vi.fn(), from: vi.fn(), single: vi.fn() }));
vi.mock("@/lib/auth", () => ({ requireCuratorSession: mocks.session }));
vi.mock("@/lib/supabase", () => ({ serviceClient: mocks.client }));
vi.mock("next/cache", () => ({ revalidatePath: mocks.revalidate }));
beforeEach(() => { vi.resetAllMocks(); mocks.session.mockResolvedValue({ displayName: "Reviewer" }); mocks.client.mockReturnValue({ rpc: mocks.rpc, from: mocks.from }); mocks.rpc.mockResolvedValue({ error: null }); mocks.from.mockReturnValue({ select: () => ({ eq: () => ({ single: mocks.single }) }) }); mocks.single.mockResolvedValue({ data: { inci_name: "Wax" }, error: null }); });
const edits: [IngredientEdit, string, Record<string, unknown>][] = [
  [{ kind: "retire", reason: " Bad ingredient " }, "retire_ingredient", { p_reason: "Bad ingredient" }],
  [{ kind: "restore", reason: " Corrected ingredient " }, "restore_ingredient", { p_reason: "Corrected ingredient" }],
  [{ kind: "information", rating: null, functions: [] }, "update_ingredient_information", { p_rating: null, p_functions: [] }],
  [{ kind: "writeup", quickFacts: ["Fact"], summary: "Summary", details: "Details" }, "update_ingredient_writeup", { p_quick_facts: ["Fact"], p_summary: "Summary", p_details: "Details" }],
  [{ kind: "rename", name: " New Wax ", slug: " ", keepPreviousName: true }, "rename_ingredient", { p_inci_name: "New Wax", p_slug: null, p_keep_previous_name: true }],
  [{ kind: "rename", name: " New Wax ", slug: " ", keepPreviousName: false }, "rename_ingredient", { p_inci_name: "New Wax", p_slug: null, p_keep_previous_name: false }],
  [{ kind: "rename", name: " Wax ", slug: " new-wax " }, "rename_ingredient", { p_inci_name: "Wax", p_slug: "new-wax", p_keep_previous_name: null }],
  [{ kind: "addAlias", alias: " Old wax ", aliasType: "inci", language: " " }, "add_ingredient_alias", { p_alias: "Old wax", p_alias_type: "inci", p_language: "en" }],
  [{ kind: "removeAlias", alias: "Old wax", language: "en" }, "remove_ingredient_alias", { p_alias: "Old wax", p_language: "en" }],
  [{ kind: "upsertTag", tag: "fragrance_allergen", source: { name: "EU", url: "https://eur-lex.europa.eu", reference: "" } }, "upsert_ingredient_tag", { p_tag: "fragrance_allergen", p_source: { name: "EU", url: "https://eur-lex.europa.eu", reference: "" } }],
  [{ kind: "publishTag", tag: "fragrance_allergen" }, "publish_ingredient_tag", { p_tag: "fragrance_allergen" }],
  [{ kind: "unpublishTag", tag: "fragrance_allergen" }, "unpublish_ingredient_tag", { p_tag: "fragrance_allergen" }],
  [{ kind: "removeTag", tag: "fragrance_allergen" }, "remove_ingredient_tag", { p_tag: "fragrance_allergen" }],
];
it.each(edits)("attributes and revalidates %s", async (edit, rpc, fields) => {
  expect(await editIngredientAction("i1", edit)).toEqual({ ok: true });
  expect(mocks.rpc).toHaveBeenCalledWith(rpc, { p_id: "i1", p_actor: "Reviewer", ...fields });
  expect(mocks.session.mock.invocationCallOrder[0]).toBeLessThan(mocks.client.mock.invocationCallOrder[0]);
  for (const path of ["/", "/ingredients", "/ingredients/i1", "/products", "/products/recent"]) expect(mocks.revalidate).toHaveBeenCalledWith(path);
  expect(mocks.revalidate).toHaveBeenCalledWith("/products/recent/[id]", "page");
});
it.each(["retire", "restore"] as const)("requires a trimmed 10 character %s reason", async (kind) => {
  expect(await editIngredientAction("i1", { kind, reason: "  short  " })).toEqual({ ok: false, error: "Enter at least 10 characters." });
  expect(mocks.rpc).not.toHaveBeenCalled();
});
it("requires a session before creating a client", async () => {
  mocks.session.mockRejectedValue(new Error("unauthorized"));
  await expect(editIngredientAction("i1", edits[0][0])).rejects.toThrow("unauthorized"); expect(mocks.client).not.toHaveBeenCalled();
});
it("returns RPC errors without revalidation", async () => {
  mocks.rpc.mockResolvedValue({ error: { message: "Conflict" } });
  expect(await editIngredientAction("i1", edits[0][0])).toEqual({ ok: false, error: "Conflict" }); expect(mocks.revalidate).not.toHaveBeenCalled();
});

it("rejects a name change without a keep or drop choice before calling the RPC", async () => {
  expect(await editIngredientAction("i1", { kind: "rename", name: "New Wax", slug: "wax" })).toEqual({ ok: false, error: "Choose whether to keep the previous INCI name as an alias." });
  expect(mocks.from).toHaveBeenCalledWith("ingredients");
  expect(mocks.rpc).not.toHaveBeenCalled();
  expect(mocks.revalidate).not.toHaveBeenCalled();
});
it("returns name lookup failures without renaming", async () => {
  mocks.single.mockResolvedValue({ data: null, error: { message: "Ingredient not found" } });
  expect(await editIngredientAction("i1", { kind: "rename", name: "Wax", slug: "wax" })).toEqual({ ok: false, error: "Ingredient not found" });
  expect(mocks.rpc).not.toHaveBeenCalled();
});
