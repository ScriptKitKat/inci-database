import { beforeEach, describe, expect, it, vi } from "vitest";
import { getRecentlyAddedProductDetail, getRecentlyAddedProducts } from "./data";
import { classifyProductSource, productPage } from "./product-source";

const mocks = vi.hoisted(() => ({ session: vi.fn(), client: vi.fn(), from: vi.fn(), notFound: vi.fn() }));
vi.mock("server-only", () => ({}));
vi.mock("@/lib/auth", () => ({ requireCuratorSession: mocks.session }));
vi.mock("@/lib/supabase", () => ({ serviceClient: mocks.client }));
vi.mock("next/navigation", () => ({ notFound: mocks.notFound }));
const calls = vi.fn();
const product = { brand_id: "b1", id: "p1", name: "Catalog serum", published: true, created_at: "2026-11-29T12:00:00Z", short_description: "A serum", brands: { name: "Catalog brand" } };
const submission = { id: "s1", brand_name: "Submitted brand", raw_ingredient_text: "Water, Wax" };
const ingredients = [
  { id: "pi1", ingredient_id: "i1", position: 1, ingredients: { inci_name: "Water", ingredient_information: { rating: "neutral", functions: ["solvent"] } } },
  { id: "pi2", ingredient_id: "i2", position: 2, ingredients: { inci_name: "Wax", ingredient_information: null } },
];
function setup(detail = false, overrides: Record<string, unknown> = {}, errorTable?: string) {
  const records: Record<string, unknown> = {
    products: detail ? product : [{ ...product, product_submissions: [submission], product_ingredients: [{ count: 2 }] }],
    product_submissions: submission, product_ingredients: ingredients,
    submission_audit: [{ submission_id: "s1", actor: "worker" }, { submission_id: "s1", actor: "Priscilla" }],
    ...overrides,
  };
  mocks.from.mockImplementation((table: string) => {
    const result = { data: records[table], error: table === errorTable ? new Error("database unavailable") : null, count: 101 };
    const methods = Object.fromEntries(["select", "eq", "not", "in", "order", "range", "limit", "returns", "maybeSingle"].map((method) => [method, (...args: unknown[]) => { calls(table, method, ...args); return query; }]));
    const query = { ...methods, then: (resolve: (value: unknown) => unknown) => Promise.resolve(result).then(resolve) };
    return query;
  });
}
beforeEach(() => {
  vi.resetAllMocks();
  mocks.session.mockResolvedValue({});
  mocks.client.mockReturnValue({ from: mocks.from });
  mocks.notFound.mockImplementation(() => { throw new Error("NOT_FOUND"); });
  setup();
});

describe("approval source", () => {
  it.each([
    ["worker", "Auto-approved by pipeline"], ["service", "Auto-approved by pipeline"],
    ["Priscilla", "Curator-approved"], ["Worker", "Curator-approved"],
    [null, "Unknown"], [undefined, "Unknown"], ["", "Unknown"], ["  ", "Unknown"],
  ])("classifies %s as %s", (actor, expected) => expect(classifyProductSource(actor)).toBe(expected));
});

describe("pagination", () => {
  it.each([undefined, "bad", "-1", "0", "1.5", "Infinity", Number.MAX_SAFE_INTEGER, ["2"]])("defaults invalid page %s to one", (value) => expect(productPage(value)).toBe(1));
});

describe("recent products list", () => {
  it("authenticates first, filters approved linked submissions, counts ingredients, and pages by catalog creation time", async () => {
    const result = await getRecentlyAddedProducts("2");
    expect(mocks.session.mock.invocationCallOrder[0]).toBeLessThan(mocks.client.mock.invocationCallOrder[0]);
    expect(result).toEqual({ page: 2, hasNextPage: true, products: [{ id: "p1", name: "Catalog serum", published: true, brand: "Catalog brand", addedAt: product.created_at, ingredientCount: 2, source: "Auto-approved by pipeline", submissionId: "s1" }] });
    expect(calls).toHaveBeenCalledWith("products", "select", "id, name, published, created_at, brands(name), product_ingredients(count), product_submissions!inner(id, brand_name)", { count: "exact" });
    expect(calls).toHaveBeenCalledWith("products", "eq", "product_submissions.status", "approved");
    expect(calls).toHaveBeenCalledWith("products", "not", "product_submissions.product_id", "is", null);
    expect(calls).toHaveBeenCalledWith("products", "order", "created_at", { ascending: false });
    expect(calls).toHaveBeenCalledWith("products", "order", "id", { ascending: false });
    expect(calls).toHaveBeenCalledWith("products", "range", 50, 99);
    expect(calls).toHaveBeenCalledWith("submission_audit", "eq", "action", "approve");
    expect(calls).toHaveBeenCalledWith("submission_audit", "in", "submission_id", ["s1"]);
    expect(calls).toHaveBeenCalledWith("submission_audit", "order", "created_at", { ascending: false });
  });
  it("falls back to submitted brand and unknown audit source", async () => {
    setup(false, { products: [{ ...product, brands: null, product_submissions: [submission], product_ingredients: [{ count: 0 }] }], submission_audit: [] });
    expect((await getRecentlyAddedProducts()).products[0]).toMatchObject({ brand: "Submitted brand", source: "Unknown", ingredientCount: 0 });
  });
  it("returns an empty page without querying audits", async () => {
    setup(false, { products: [] });
    expect((await getRecentlyAddedProducts()).products).toEqual([]);
    expect(mocks.from).toHaveBeenCalledTimes(1);
  });
});

describe("recent product detail", () => {
  it("loads ordered catalog ingredients, optional ratings, label, and approval source", async () => {
    setup(true);
    const result = await getRecentlyAddedProductDetail("p1");
    expect(mocks.session.mock.invocationCallOrder[0]).toBeLessThan(mocks.client.mock.invocationCallOrder[0]);
    expect(result).toMatchObject({ name: "Catalog serum", published: true, brandId: "b1", brand: "Catalog brand", shortDescription: "A serum", rawIngredientText: "Water, Wax", source: "Auto-approved by pipeline", submissionId: "s1", ingredients: [
      { id: "pi1", ingredientId: "i1", position: 1, name: "Water", rating: "neutral", functions: ["solvent"] },
      { id: "pi2", ingredientId: "i2", position: 2, name: "Wax", rating: null, functions: null },
    ] });
    expect(calls).toHaveBeenCalledWith("products", "eq", "id", "p1");
    expect(calls).toHaveBeenCalledWith("product_submissions", "eq", "status", "approved");
    expect(calls).toHaveBeenCalledWith("product_submissions", "eq", "product_id", "p1");
    expect(calls).toHaveBeenCalledWith("product_submissions", "limit", 1);
    expect(calls).toHaveBeenCalledWith("product_ingredients", "eq", "product_id", "p1");
    expect(calls).toHaveBeenCalledWith("product_ingredients", "order", "position");
    expect(calls).toHaveBeenCalledWith("product_ingredients", "select", "id, ingredient_id, position, ingredients(inci_name, ingredient_information!ingredient_id(rating, functions))");
  });
  it("shows legacy products without an approved submission", async () => {
    setup(true, { product_submissions: null });
    expect(await getRecentlyAddedProductDetail("p1")).toMatchObject({ submissionId: null, rawIngredientText: null, source: "Unknown", ingredientCount: 2 });
    expect(mocks.from).not.toHaveBeenCalledWith("submission_audit");
  });
  it("returns notFound only for a missing product", async () => {
    setup(true, { products: null });
    await expect(getRecentlyAddedProductDetail("missing")).rejects.toThrow("NOT_FOUND");
    expect(mocks.from).toHaveBeenCalledTimes(1);
  });
});

describe.each(["list", "detail"])("%s data safety", (kind) => {
  const load = () => kind === "list" ? getRecentlyAddedProducts() : getRecentlyAddedProductDetail("p1");
  it("does not access data if authentication fails", async () => {
    mocks.session.mockRejectedValue(new Error("unauthorized"));
    await expect(load()).rejects.toThrow("unauthorized");
    expect(mocks.client).not.toHaveBeenCalled();
  });
  it.each(kind === "list" ? ["products", "submission_audit"] : ["products", "product_submissions", "product_ingredients", "submission_audit"])("surfaces %s database errors", async (table) => {
    setup(kind === "detail", {}, table);
    await expect(load()).rejects.toThrow("database unavailable");
    expect(mocks.notFound).not.toHaveBeenCalled();
  });
});
