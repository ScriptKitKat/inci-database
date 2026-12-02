import { beforeEach, expect, it, vi } from "vitest";
import { getCleanupCatalog, getMergedIngredient } from "./cleanup-data";
const mocks = vi.hoisted(() => ({ session: vi.fn(), client: vi.fn(), from: vi.fn(), rpc: vi.fn() }));
vi.mock("server-only", () => ({}));
vi.mock("@/lib/auth", () => ({ requireCuratorSession: mocks.session }));
vi.mock("@/lib/supabase", () => ({ serviceClient: mocks.client }));
beforeEach(() => {
  vi.resetAllMocks(); mocks.session.mockResolvedValue({}); mocks.client.mockReturnValue({ from: mocks.from, rpc: mocks.rpc });
  mocks.rpc.mockImplementation(async (name: string) => ({ data: name === "preview_curator_undo" ? [{ audit_id: "audit", ok: true, error: null, changes: [] }] : [{ id: "f", slug: "function", usage: 2001 }], error: null }));
  mocks.from.mockImplementation((table: string) => {
    const chain = { select: () => chain, eq: () => chain, order: () => chain, single: vi.fn().mockResolvedValue({ data: { merged_into_id: null }, error: null }), then: (resolve: (value: unknown) => unknown) => Promise.resolve({ data: table === "brands" ? [{ id: "b", name: "Brand", products: [{ count: 3 }] }] : [{ id: "audit", entity_id: "b" }], error: null }).then(resolve) };
    return chain;
  });
});
it("gets function counts in SQL without truncating ingredient usage at the API row limit", async () => {
  expect((await getCleanupCatalog("ingredient_function")).functions).toEqual([{ id: "f", slug: "function", usage: 2001 }]);
  expect(mocks.rpc).toHaveBeenCalledWith("curator_function_catalog"); expect(mocks.from).not.toHaveBeenCalledWith("ingredient_information");
});
it("loads brand counts and entity history", async () => {
  expect(await getCleanupCatalog("brand")).toMatchObject({ brands: [{ id: "b", usage: 3 }], history: [{ id: "audit", entity_id: "b", undo: { ok: true } }] });
  expect(mocks.rpc).toHaveBeenCalledWith("preview_curator_undo", { p_audit_ids: ["audit"] });
});
it("does not query a survivor for an unmerged ingredient", async () => {
  expect(await getMergedIngredient("i")).toBeNull(); expect(mocks.from).toHaveBeenCalledTimes(1);
});
it.each([() => getCleanupCatalog("brand"), () => getCleanupCatalog("ingredient_function"), () => getMergedIngredient("i")])("requires a session %s", async (load) => {
  mocks.session.mockRejectedValue(new Error("unauthorized")); await expect(load()).rejects.toThrow("unauthorized"); expect(mocks.client).not.toHaveBeenCalled();
});
it.each(["curator_function_catalog", "preview_curator_undo"])("surfaces %s errors", async (failing) => {
  mocks.rpc.mockImplementation(async (name: string) => name === failing ? { error: new Error("Unavailable") } : { data: [], error: null });
  await expect(getCleanupCatalog("ingredient_function")).rejects.toThrow("Unavailable");
});
