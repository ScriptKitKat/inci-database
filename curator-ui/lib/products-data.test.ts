import { beforeEach, expect, it, vi } from "vitest";
import { getProductBrands, getProductHistory, getProducts } from "./data";

const mocks = vi.hoisted(() => ({ session: vi.fn(), client: vi.fn(), from: vi.fn(), rpc: vi.fn() }));
vi.mock("server-only", () => ({}));
vi.mock("@/lib/auth", () => ({ requireCuratorSession: mocks.session }));
vi.mock("@/lib/supabase", () => ({ serviceClient: mocks.client }));
const calls = vi.fn();
function setup(errorTable?: string, empty = false) {
  const data: Record<string, unknown[]> = {
    products: [{ id: "p1", name: "Serum", published: false, created_at: "2026-11-30", brands: { name: "Brand" } }],
    brands: [{ id: "b1", name: "Brand" }],
    curator_audit: [{ id: "a1", action: "republish" }],
  };
  mocks.from.mockImplementation((table: string) => {
    const query = {
      ...Object.fromEntries(["select", "ilike", "or", "eq", "order", "range", "returns"].map((method) => [method, (...args: unknown[]) => { calls(table, method, ...args); return query; }])),
      then: (resolve: (value: unknown) => unknown) => Promise.resolve({ data: empty ? [] : data[table], count: 101, error: table === errorTable ? new Error("database unavailable") : null }).then(resolve),
    };
    return query;
  });
}
beforeEach(() => {
  vi.resetAllMocks(); mocks.session.mockResolvedValue({}); mocks.client.mockReturnValue({ from: mocks.from, rpc: mocks.rpc }); setup();
  mocks.rpc.mockResolvedValue({ data: [{ audit_id: "a1", ok: true, error: null, changes: [] }], error: null });
});

it("pages all catalog products, searches product and matching brand IDs, and filters publication", async () => {
  expect(await getProducts("2", "Brand", "pulled-back")).toEqual({
    products: [{ id: "p1", name: "Serum", published: false, brand: "Brand", addedAt: "2026-11-30" }],
    page: 2, q: "Brand", publication: "pulled-back", hasNextPage: true,
  });
  expect(calls).toHaveBeenCalledWith("brands", "ilike", "name", "%Brand%");
  expect(calls).toHaveBeenCalledWith("products", "or", "name.ilike.%Brand%,brand_id.in.(b1)");
  expect(calls).toHaveBeenCalledWith("products", "eq", "published", false);
  expect(calls).toHaveBeenCalledWith("products", "range", 50, 99);
  expect(calls).toHaveBeenCalledWith("products", "order", "created_at", { ascending: false });
  expect(calls).toHaveBeenCalledWith("products", "order", "id", { ascending: false });
});
it("strips wildcards and filter metacharacters before constructing search filters", async () => {
  const result = await getProducts(1, '  Brand%,_().:*"\\Serum  ');
  expect(result.q).toBe("Brand Serum");
  expect(calls).toHaveBeenCalledWith("brands", "ilike", "name", "%Brand Serum%");
  expect(calls).toHaveBeenCalledWith("products", "or", "name.ilike.%Brand Serum%,brand_id.in.(b1)");
});
it("uses a name-only filter when no brands match", async () => {
  setup(undefined, true); await getProducts(1, "Serum");
  expect(calls).toHaveBeenCalledWith("products", "or", "name.ilike.%Serum%");
});
it("defaults invalid pagination and filters and skips brand search for an empty query", async () => {
  expect(await getProducts("bad", "", "invalid")).toMatchObject({ page: 1, publication: "all" });
  expect(mocks.from).not.toHaveBeenCalledWith("brands");
  expect(calls.mock.calls.some((call) => call[1] === "eq")).toBe(false);
});
it("filters published products", async () => {
  await getProducts(1, "", "published"); expect(calls).toHaveBeenCalledWith("products", "eq", "published", true);
});
it("lists existing brands alphabetically", async () => {
  expect(await getProductBrands()).toEqual([{ id: "b1", name: "Brand" }]);
  expect(calls).toHaveBeenCalledWith("brands", "order", "name");
  expect(calls).toHaveBeenCalledWith("brands", "eq", "retired", false);
});
it("loads only the requested product history newest first in audit order with undo plans", async () => {
  expect(await getProductHistory("p1")).toEqual([{ id: "a1", action: "republish", undo: { audit_id: "a1", ok: true, error: null, changes: [] } }]);
  expect(calls).toHaveBeenCalledWith("curator_audit", "select", "id, action, actor, before, after, reason, created_at, undoes_id");
  expect(calls).toHaveBeenCalledWith("curator_audit", "eq", "entity_type", "product");
  expect(calls).toHaveBeenCalledWith("curator_audit", "eq", "entity_id", "p1");
  expect(calls).toHaveBeenCalledWith("curator_audit", "order", "seq", { ascending: false });
  expect(mocks.rpc).toHaveBeenCalledWith("preview_curator_undo", { p_audit_ids: ["a1"] });
});
const loads = [() => getProducts(), () => getProductBrands(), () => getProductHistory("p1")];
it.each(loads)("requires session before any data query %s", async (load) => {
  mocks.session.mockRejectedValue(new Error("unauthorized"));
  await expect(load()).rejects.toThrow("unauthorized"); expect(mocks.client).not.toHaveBeenCalled();
});
it.each(loads)("authenticates before creating the client %s", async (load) => {
  await load(); expect(mocks.session.mock.invocationCallOrder[0]).toBeLessThan(mocks.client.mock.invocationCallOrder[0]);
});
it.each([[() => getProducts(), "products"], [() => getProducts(1, "Brand"), "brands"], [() => getProductBrands(), "brands"], [() => getProductHistory("p1"), "curator_audit"]] as const)("surfaces database errors %s", async (load, table) => {
  setup(table); await expect(load()).rejects.toThrow("database unavailable");
});
it("returns empty lists", async () => {
  setup(undefined, true);
  expect((await getProducts()).products).toEqual([]); expect(await getProductBrands()).toEqual([]); expect(await getProductHistory("p1")).toEqual([]);
});

it("ignores repeated query parameters", async () => {
  expect(await getProducts(["2"], ["Serum", "Brand"], ["published"])).toMatchObject({ page: 1, q: "", publication: "all" });
  expect(mocks.from).not.toHaveBeenCalledWith("brands");
});
