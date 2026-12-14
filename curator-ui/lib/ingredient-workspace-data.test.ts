import { beforeEach, expect, it, vi } from "vitest";
import { getIngredients, getIngredientWorkspace } from "./ingredient-workspace-data";

const mocks = vi.hoisted(() => ({ session: vi.fn(), client: vi.fn(), from: vi.fn(), rpc: vi.fn(), notFound: vi.fn() }));
vi.mock("server-only", () => ({}));
vi.mock("@/lib/auth", () => ({ requireCuratorSession: mocks.session }));
vi.mock("@/lib/supabase", () => ({ serviceClient: mocks.client }));
vi.mock("next/navigation", () => ({ notFound: mocks.notFound }));
const calls = vi.fn();
function setup(errorTable?: string, missing = false) {
  const records: Record<string, unknown> = {
    ingredients: [{ id: "i1", inci_name: "Wax", retired: true }],
    ingredient_aliases: [{ alias: "Old wax", alias_type: "inci", language: "en" }],
    product_ingredients: [{ products: { id: "p1", name: "Serum", published: true } }, { products: { id: "p1", name: "Serum", published: true } }],
    curator_audit: [{ id: "a1", action: "retire" }],
    ingredient_tags: [{ tag: "fragrance_allergen", source: { name: "EU" }, origin: "import", review_status: "draft", reviewed_by: null, reviewed_at: null, review_note: null }],
    ingredient_tag_catalog: [{ slug: "fragrance_allergen", label: "Fragrance allergen", kind: "watch", active: true }],
  };
  mocks.from.mockImplementation((table: string) => {
    const result = () => ({ data: missing ? null : records[table], error: table === errorTable ? new Error("unavailable") : null, count: 101 });
    const query = {
      ...Object.fromEntries(["select", "ilike", "eq", "order", "range", "returns"].map((method) => [method, (...args: unknown[]) => { calls(table, method, ...args); return query; }])),
      maybeSingle: async () => ({ ...result(), data: missing ? null : { id: "i1", inci_name: "Wax", retired: true } }),
      then: (resolve: (value: unknown) => unknown) => Promise.resolve(result()).then(resolve),
    };
    return query;
  });
}
beforeEach(() => {
  vi.resetAllMocks(); mocks.session.mockResolvedValue({}); mocks.client.mockReturnValue({ from: mocks.from, rpc: mocks.rpc });
  mocks.rpc.mockResolvedValue({ data: [{ audit_id: "a1", ok: false, error: "Merges cannot be undone.", changes: [] }], error: null });
  mocks.notFound.mockImplementation(() => { throw new Error("NOT_FOUND"); }); setup();
});
it("sanitizes INCI search, filters retired, and pages by 50", async () => {
  expect(await getIngredients("2", " Wax%,_( ).:* ", "retired")).toMatchObject({ page: 2, q: "Wax", state: "retired", hasNextPage: true });
  expect(calls).toHaveBeenCalledWith("ingredients", "ilike", "inci_name", "%Wax%");
  expect(calls).toHaveBeenCalledWith("ingredients", "eq", "retired", true);
  expect(calls).toHaveBeenCalledWith("ingredients", "range", 50, 99);
});
it("filters active and defaults invalid query parameters", async () => {
  await getIngredients(1, "", "active"); expect(calls).toHaveBeenCalledWith("ingredients", "eq", "retired", false);
  calls.mockClear();
  expect(await getIngredients(["2"], ["Wax"], ["retired"])).toMatchObject({ page: 1, q: "", state: "all" });
  expect(calls.mock.calls.some((call) => call[1] === "eq" || call[1] === "ilike")).toBe(false);
});
it("loads aliases, distinct used-in products, and ingredient-only history", async () => {
  const result = await getIngredientWorkspace("i1");
  expect(result.products).toEqual([{ id: "p1", name: "Serum", published: true }]);
  expect(result.aliases).toHaveLength(1); expect(result.history).toEqual([{ id: "a1", action: "retire", undo: { audit_id: "a1", ok: false, error: "Merges cannot be undone.", changes: [] } }]);
  expect(calls).toHaveBeenCalledWith("product_ingredients", "eq", "ingredient_id", "i1");
  expect(result.tags).toEqual([{ tag: "fragrance_allergen", source: { name: "EU" }, origin: "import", review_status: "draft", reviewed_by: null, reviewed_at: null, review_note: null }]);
  expect(result.tagCatalog).toEqual([{ slug: "fragrance_allergen", label: "Fragrance allergen", kind: "watch", active: true }]);
  expect(calls).toHaveBeenCalledWith("ingredient_tags", "eq", "ingredient_id", "i1");
  expect(calls).toHaveBeenCalledWith("ingredient_tag_catalog", "order", "sort_order");
  expect(calls).toHaveBeenCalledWith("curator_audit", "eq", "entity_type", "ingredient");
  expect(calls).toHaveBeenCalledWith("curator_audit", "eq", "entity_id", "i1");
  expect(calls).toHaveBeenCalledWith("curator_audit", "order", "seq", { ascending: false });
  expect(mocks.rpc).toHaveBeenCalledWith("preview_curator_undo", { p_audit_ids: ["a1"] });
});
it("only returns notFound for missing ingredient IDs", async () => {
  setup(undefined, true); await expect(getIngredientWorkspace("missing")).rejects.toThrow("NOT_FOUND");
  expect(mocks.from).toHaveBeenCalledTimes(1);
});
it("handles empty catalog and unused workspace", async () => {
  setup(undefined, true); expect((await getIngredients()).ingredients).toEqual([]);
});
it.each([() => getIngredients(), () => getIngredientWorkspace("i1")])("authenticates before data access %s", async (load) => {
  await load(); expect(mocks.session.mock.invocationCallOrder[0]).toBeLessThan(mocks.client.mock.invocationCallOrder[0]);
  mocks.client.mockClear(); mocks.session.mockRejectedValue(new Error("unauthorized"));
  await expect(load()).rejects.toThrow("unauthorized"); expect(mocks.client).not.toHaveBeenCalled();
});
it.each(["ingredients", "ingredient_aliases", "product_ingredients", "curator_audit"])("surfaces %s failures", async (table) => {
  setup(table); await expect(getIngredientWorkspace("i1")).rejects.toThrow("unavailable"); expect(mocks.notFound).not.toHaveBeenCalled();
});
it("surfaces catalog errors", async () => { setup("ingredients"); await expect(getIngredients()).rejects.toThrow("unavailable"); });
