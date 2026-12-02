import { beforeEach, expect, it, vi } from "vitest";
import { applyBulkAction, previewBulkAction } from "./bulk-actions";
import type { BulkRequest } from "@/lib/curator-changes";

const mocks = vi.hoisted(() => ({ session: vi.fn(), client: vi.fn(), rpc: vi.fn(), revalidate: vi.fn() }));
vi.mock("server-only", () => ({}));
vi.mock("@/lib/auth", () => ({ requireCuratorSession: mocks.session }));
vi.mock("@/lib/supabase", () => ({ serviceClient: mocks.client }));
vi.mock("next/cache", () => ({ revalidatePath: mocks.revalidate }));
const request: BulkRequest = { entity: "product", operation: "unpublish", ids: ["p1", "p2"], target: null };
const merge: BulkRequest = { entity: "brand", operation: "merge", ids: ["b1"], target: "b2" };
const items = [{ id: "p1", label: "Serum", ok: true, error: null, affected: null }, { id: "p2", label: "Toner", ok: false, error: "Already pulled back.", affected: null }];
const fields = { p_entity: "product", p_operation: "unpublish", p_ids: ["p1", "p2"], p_target: null, p_actor: "Reviewer", p_reason: "Wrong label photos" };
beforeEach(() => {
  vi.resetAllMocks(); mocks.session.mockResolvedValue({ displayName: "Reviewer" });
  mocks.client.mockReturnValue({ rpc: mocks.rpc });
  mocks.rpc.mockImplementation(async (name: string) => ({ data: name === "preview_curator_bulk" ? { items, expected: { p1: "h1", p2: "h2" } } : { items }, error: null }));
});

it("previews with server attribution and does not refresh pages", async () => {
  expect(await previewBulkAction(request, " Wrong label photos ")).toEqual({ ok: true, preview: { items, expected: { p1: "h1", p2: "h2" } } });
  expect(mocks.rpc).toHaveBeenCalledWith("preview_curator_bulk", fields); expect(mocks.revalidate).not.toHaveBeenCalled();
});
it("applies with the preview's expected state and reports per-item results", async () => {
  expect(await applyBulkAction(request, "Wrong label photos", true, { p1: "h1", p2: "h2" })).toEqual({ ok: true, items });
  expect(mocks.rpc).toHaveBeenCalledWith("apply_curator_bulk", { ...fields, p_expected: { p1: "h1", p2: "h2" } });
  expect(mocks.revalidate).toHaveBeenCalledWith("/products");
});
it("passes the survivor for merges", async () => {
  await previewBulkAction(merge, "Duplicate brand names");
  expect(mocks.rpc).toHaveBeenCalledWith("preview_curator_bulk", expect.objectContaining({ p_entity: "brand", p_operation: "merge", p_target: "b2" }));
});
it.each<[string, BulkRequest]>([
  ["unknown operation", { ...request, operation: "delete" as BulkRequest["operation"] }],
  ["operation from another entity", { ...request, operation: "retire" }],
  ["empty selection", { ...request, ids: [] }],
  ["oversized selection", { ...request, ids: Array.from({ length: 101 }, (_, index) => `p${index}`) }],
  ["merge without survivor", { ...merge, target: null }],
  ["survivor without merge", { ...request, target: "p9" }],
])("rejects %s before the database", async (_, invalid) => {
  expect((await previewBulkAction(invalid, "Wrong label photos")).ok).toBe(false);
  expect((await applyBulkAction(invalid, "Wrong label photos", true, {})).ok).toBe(false);
  expect(mocks.rpc).not.toHaveBeenCalled();
});
it.each<[string, boolean, Record<string, string> | null]>([["short", true, {}], ["Wrong label photos", false, {}], ["Wrong label photos", true, null]])("gates apply on reason, confirmation and preview %s", async (reason, confirmed, expected) => {
  expect((await applyBulkAction(request, reason, confirmed, expected)).ok).toBe(false); expect(mocks.rpc).not.toHaveBeenCalled();
});
it("returns database errors without refreshing", async () => {
  mocks.rpc.mockResolvedValue({ error: { message: "unsupported bulk action" } });
  expect(await previewBulkAction(request, "Wrong label photos")).toEqual({ ok: false, error: "unsupported bulk action" });
  expect(await applyBulkAction(request, "Wrong label photos", true, {})).toEqual({ ok: false, error: "unsupported bulk action" });
  expect(mocks.revalidate).not.toHaveBeenCalled();
});
it.each([() => previewBulkAction(request, "Wrong label photos"), () => applyBulkAction(request, "Wrong label photos", true, {})])("authenticates before accessing the database %s", async (load) => {
  mocks.session.mockRejectedValue(new Error("unauthorized")); await expect(load()).rejects.toThrow("unauthorized"); expect(mocks.client).not.toHaveBeenCalled();
});
