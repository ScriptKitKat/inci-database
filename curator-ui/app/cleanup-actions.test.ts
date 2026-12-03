import { beforeEach, expect, it, vi } from "vitest";
import { applyCleanupAction, previewCleanupAction, searchMergeIngredientsAction, updateBrandAction } from "./cleanup-actions";
import type { CleanupPreview, CleanupRequest } from "@/lib/curator-cleanup";

const mocks = vi.hoisted(() => ({ session: vi.fn(), client: vi.fn(), rpc: vi.fn(), from: vi.fn(), revalidate: vi.fn() }));
vi.mock("server-only", () => ({}));
vi.mock("@/lib/auth", () => ({ requireCuratorSession: mocks.session }));
vi.mock("@/lib/supabase", () => ({ serviceClient: mocks.client }));
vi.mock("next/cache", () => ({ revalidatePath: mocks.revalidate }));
const preview = { errors: [], usage_count: 2 };
const cases: [CleanupRequest, string, string, Record<string, unknown>][] = [
  [{ kind: "ingredientMerge", source: "s", target: "t" }, "preview_ingredient_merge", "merge_ingredients", { p_source: "s", p_target: "t" }],
  [{ kind: "brandMerge", source: "s", target: "t" }, "preview_brand_merge", "merge_brands", { p_source: "s", p_target: "t" }],
  ...(["rename", "merge", "retire", "restore"] as const).map((operation): [CleanupRequest, string, string, Record<string, unknown>] => [
    { kind: "function", source: "slug", target: " target ", operation }, "preview_ingredient_function", `${operation}_ingredient_function`, { p_source: "slug", ...(["rename", "merge"].includes(operation) ? { p_target: "target" } : {}) },
  ]),
];
beforeEach(() => {
  vi.resetAllMocks(); mocks.session.mockResolvedValue({ displayName: "Reviewer" });
  mocks.client.mockReturnValue({ rpc: mocks.rpc, from: mocks.from }); mocks.rpc.mockResolvedValue({ data: preview, error: null });
});
it.each(cases)("previews %s behind a session without mutation", async (request, rpc, _, fields) => {
  expect(await previewCleanupAction(request)).toEqual({ ok: true, preview });
  expect(mocks.rpc).toHaveBeenCalledWith(rpc, request.kind === "function" ? { p_source: request.source, p_operation: request.operation, p_target: fields.p_target || null } : fields);
  expect(mocks.session.mock.invocationCallOrder[0]).toBeLessThan(mocks.client.mock.invocationCallOrder[0]);
  expect(mocks.revalidate).not.toHaveBeenCalled();
});
it.each(cases)("applies %s with server attribution and expected state", async (request, _, rpc, fields) => {
  expect(await applyCleanupAction(request, " Cleanup duplicate ", true, preview)).toEqual({ ok: true });
  expect(mocks.rpc).toHaveBeenCalledWith(rpc, { ...fields, p_actor: "Reviewer", p_reason: "Cleanup duplicate", p_expected: preview });
  for (const path of ["/", "/ingredients", "/functions", "/brands", "/products", "/products/recent"]) expect(mocks.revalidate).toHaveBeenCalledWith(path);
  expect(mocks.revalidate).toHaveBeenCalledWith("/ingredients/[id]", "page");
  expect(mocks.revalidate).toHaveBeenCalledWith("/products/recent/[id]", "page");
});
it.each<[boolean, CleanupPreview | null]>([[false, preview], [true, null], [true, { errors: ["Conflict"] }]])("requires a valid confirmed preview %s", async (confirmed, expected) => {
  expect((await applyCleanupAction(cases[0][0], "Duplicate ingredient", confirmed, expected)).ok).toBe(false); expect(mocks.rpc).not.toHaveBeenCalled();
});
it("checks the trimmed reason", async () => {
  expect(await applyCleanupAction(cases[0][0], " short ", true, preview)).toEqual({ ok: false, error: "Enter at least 10 characters." }); expect(mocks.rpc).not.toHaveBeenCalled();
});
it("updates brand details with attribution and trimmed fields", async () => {
  expect(await updateBrandAction("b1", " Brand ", " brand ", " Correct details ", true)).toEqual({ ok: true });
  expect(mocks.rpc).toHaveBeenCalledWith("update_brand", { p_id: "b1", p_name: "Brand", p_slug: "brand", p_actor: "Reviewer", p_reason: "Correct details" });
});
it.each([[" short ", true], ["Correct details", false]])("gates brand edits %s", async (reason, confirmed) => {
  expect((await updateBrandAction("b1", "Brand", "brand", String(reason), Boolean(confirmed))).ok).toBe(false); expect(mocks.rpc).not.toHaveBeenCalled();
});
const loads = [() => previewCleanupAction(cases[0][0]), () => applyCleanupAction(cases[0][0], "Cleanup duplicate", true, preview), () => updateBrandAction("b", "Brand", "brand", "Correct details", true), () => searchMergeIngredientsAction("s", "wax")];
it.each(loads)("authenticates before accessing the database %s", async (load) => {
  mocks.session.mockRejectedValue(new Error("unauthorized")); await expect(load()).rejects.toThrow("unauthorized"); expect(mocks.client).not.toHaveBeenCalled();
});
it.each(loads.slice(0, 3))("returns database errors without revalidation %s", async (load) => {
  mocks.rpc.mockResolvedValue({ error: { message: "Conflict" } }); expect(await load()).toEqual({ ok: false, error: "Conflict" }); expect(mocks.revalidate).not.toHaveBeenCalled();
});
it("searches only active local ingredients excluding source", async () => {
  const chain = { select: vi.fn(), eq: vi.fn(), neq: vi.fn(), ilike: vi.fn(), order: vi.fn(), limit: vi.fn().mockResolvedValue({ data: [{ id: "t", inci_name: "Wax" }], error: null }) };
  for (const method of [chain.select, chain.eq, chain.neq, chain.ilike, chain.order]) method.mockReturnValue(chain);
  mocks.from.mockReturnValue(chain);
  expect(await searchMergeIngredientsAction("s", " Wax%,_ ")).toEqual({ ok: true, ingredients: [{ id: "t", inci_name: "Wax" }] });
  expect(chain.eq).toHaveBeenCalledWith("retired", false); expect(chain.neq).toHaveBeenCalledWith("id", "s"); expect(chain.ilike).toHaveBeenCalledWith("inci_name", "%Wax%"); expect(chain.limit).toHaveBeenCalledWith(25);
});
it("does not query for short searches", async () => { expect(await searchMergeIngredientsAction("s", "a")).toEqual({ ok: true, ingredients: [] }); expect(mocks.client).not.toHaveBeenCalled(); });
it("surfaces search errors", async () => {
  const chain = { select: () => chain, eq: () => chain, neq: () => chain, ilike: () => chain, order: () => chain, limit: async () => ({ error: { message: "Unavailable" } }) };
  mocks.from.mockReturnValue(chain); expect(await searchMergeIngredientsAction("s", "wax")).toEqual({ ok: false, error: "Unavailable" });
});
