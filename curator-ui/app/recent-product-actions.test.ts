import { beforeEach, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({ session: vi.fn(), client: vi.fn(), rpc: vi.fn(), revalidate: vi.fn() }));
vi.mock("@/lib/auth", () => ({ requireCuratorSession: mocks.session }));
vi.mock("@/lib/supabase", () => ({ serviceClient: mocks.client }));
vi.mock("next/cache", () => ({ revalidatePath: mocks.revalidate }));
import { republishProductAction, updateProductDetailsAction, unpublishProductAction, reviseProductIngredientsAction } from "./actions";

beforeEach(() => {
  vi.resetAllMocks();
  mocks.session.mockResolvedValue({ displayName: "Priscilla" });
  mocks.client.mockReturnValue({ rpc: mocks.rpc });
  mocks.rpc.mockResolvedValue({ error: null });
});

it.each(["hide", "revise"])("requires session before %s RPC", async (kind) => {
  mocks.session.mockRejectedValue(new Error("unauthorized"));
  await expect(kind === "hide" ? unpublishProductAction("p1", "Incorrect product") : reviseProductIngredientsAction("p1", ["i2", "i1"])).rejects.toThrow("unauthorized");
  expect(mocks.client).not.toHaveBeenCalled();
});
it("trims and validates the reason and passes the reviewer to unpublish", async () => {
  expect(await unpublishProductAction("p1", " short ")).toEqual({ ok: false, error: "Enter at least 10 characters." });
  expect(mocks.rpc).not.toHaveBeenCalled();
  expect(await unpublishProductAction("p1", " Incorrect product ")).toEqual({ ok: true });
  expect(mocks.rpc).toHaveBeenCalledWith("unpublish_product", { p_product_id: "p1", p_reason: "Incorrect product", p_actor: "Priscilla" });
  expect(mocks.revalidate.mock.calls).toEqual([["/products"], ["/products/recent"], ["/products/recent/p1"]]);
});
it("passes the complete ordered list and reviewer to revision", async () => {
  expect(await reviseProductIngredientsAction("p1", ["i2", "i1"])).toEqual({ ok: true });
  expect(mocks.rpc).toHaveBeenCalledWith("revise_product_ingredients", { p_product_id: "p1", p_ingredient_ids: ["i2", "i1"], p_actor: "Priscilla" });
  expect(mocks.revalidate.mock.calls).toEqual([["/products"], ["/products/recent"], ["/products/recent/p1"]]);
});
it.each(["hide", "revise"])("surfaces %s RPC errors without revalidation", async (kind) => {
  mocks.rpc.mockResolvedValue({ error: { message: "Database refused" } });
  expect(await (kind === "hide" ? unpublishProductAction("p1", "Incorrect product") : reviseProductIngredientsAction("p1", ["i2"]))).toEqual({ ok: false, error: "Database refused" });
  expect(mocks.revalidate).not.toHaveBeenCalled();
});

const newActions = [() => republishProductAction("p1", " Corrected product "), () => updateProductDetailsAction("p1", { name: " Serum ", brandId: "b1", shortDescription: " Description " })];
it.each(newActions)("requires session before new product RPC %s", async (action) => {
  mocks.session.mockRejectedValue(new Error("unauthorized"));
  await expect(action()).rejects.toThrow("unauthorized"); expect(mocks.client).not.toHaveBeenCalled();
});
it("validates trimmed republish reasons and passes actor", async () => {
  expect(await republishProductAction("p1", " short ")).toEqual({ ok: false, error: "Enter at least 10 characters." });
  expect(mocks.rpc).not.toHaveBeenCalled();
  expect(await newActions[0]()).toEqual({ ok: true });
  expect(mocks.rpc).toHaveBeenCalledWith("republish_product", { p_product_id: "p1", p_reason: "Corrected product", p_actor: "Priscilla" });
});
it("normalizes details and passes reviewer", async () => {
  expect(await newActions[1]()).toEqual({ ok: true });
  expect(mocks.rpc).toHaveBeenCalledWith("update_product_details", { p_product_id: "p1", p_name: "Serum", p_brand_id: "b1", p_short_description: "Description", p_actor: "Priscilla" });
  await updateProductDetailsAction("p1", { name: "Serum", brandId: "b1", shortDescription: "  " });
  expect(mocks.rpc).toHaveBeenLastCalledWith("update_product_details", expect.objectContaining({ p_short_description: null }));
});
it.each(newActions)("revalidates all product pages after success %s", async (action) => {
  await action(); expect(mocks.revalidate.mock.calls).toEqual([["/products"], ["/products/recent"], ["/products/recent/p1"]]);
});
it.each(newActions)("returns new RPC errors without revalidation %s", async (action) => {
  mocks.rpc.mockResolvedValue({ error: { message: "Database refused" } });
  expect(await action()).toEqual({ ok: false, error: "Database refused" }); expect(mocks.revalidate).not.toHaveBeenCalled();
});
