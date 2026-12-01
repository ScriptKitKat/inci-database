import { beforeEach, expect, it, vi } from "vitest";
import { editIngredientAction, type IngredientEdit } from "./ingredient-workspace-actions";

const mocks = vi.hoisted(() => ({ session: vi.fn(), rpc: vi.fn(), client: vi.fn(), revalidate: vi.fn() }));
vi.mock("@/lib/auth", () => ({ requireCuratorSession: mocks.session }));
vi.mock("@/lib/supabase", () => ({ serviceClient: mocks.client }));
vi.mock("next/cache", () => ({ revalidatePath: mocks.revalidate }));
beforeEach(() => { vi.resetAllMocks(); mocks.session.mockResolvedValue({ displayName: "Reviewer" }); mocks.client.mockReturnValue({ rpc: mocks.rpc }); mocks.rpc.mockResolvedValue({ error: null }); });
const edits: [IngredientEdit, string, Record<string, unknown>][] = [
  [{ kind: "retire", reason: " Bad ingredient " }, "retire_ingredient", { p_reason: "Bad ingredient" }],
  [{ kind: "restore", reason: " Corrected ingredient " }, "restore_ingredient", { p_reason: "Corrected ingredient" }],
  [{ kind: "information", rating: null, functions: [] }, "update_ingredient_information", { p_rating: null, p_functions: [] }],
  [{ kind: "writeup", quickFacts: ["Fact"], summary: "Summary", details: "Details" }, "update_ingredient_writeup", { p_quick_facts: ["Fact"], p_summary: "Summary", p_details: "Details" }],
  [{ kind: "rename", name: " Wax ", slug: " " }, "rename_ingredient", { p_inci_name: "Wax", p_slug: null }],
  [{ kind: "addAlias", alias: " Old wax ", aliasType: "inci", language: " " }, "add_ingredient_alias", { p_alias: "Old wax", p_alias_type: "inci", p_language: "en" }],
  [{ kind: "removeAlias", alias: "Old wax", language: "en" }, "remove_ingredient_alias", { p_alias: "Old wax", p_language: "en" }],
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
