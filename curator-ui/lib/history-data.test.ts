import { beforeEach, expect, it, vi } from "vitest";
import { withUndoPlans } from "./history-data";

const mocks = vi.hoisted(() => ({ client: vi.fn(), rpc: vi.fn() }));
vi.mock("server-only", () => ({}));
vi.mock("@/lib/supabase", () => ({ serviceClient: mocks.client }));
const entry = (id: string) => ({ id, action: "retire", actor: "Reviewer", before: {}, after: {}, reason: null, created_at: "2026-12-02T12:00:00Z", undoes_id: null });
beforeEach(() => { vi.resetAllMocks(); mocks.client.mockReturnValue({ rpc: mocks.rpc }); });

it("does not query for empty history", async () => {
  expect(await withUndoPlans([])).toEqual([]); expect(mocks.client).not.toHaveBeenCalled();
});
it("attaches each plan to its entry in one round trip and marks entries without a plan as not undoable", async () => {
  mocks.rpc.mockResolvedValue({ data: [{ audit_id: "a2", ok: true, error: null, changes: [{ field: "retired", current: true, restored: false }] }], error: null });
  const result = await withUndoPlans([entry("a1"), entry("a2")]);
  expect(mocks.rpc).toHaveBeenCalledTimes(1); expect(mocks.rpc).toHaveBeenCalledWith("preview_curator_undo", { p_audit_ids: ["a1", "a2"] });
  expect(result.map((item) => item.undo)).toEqual([
    { audit_id: "a1", ok: false, error: "Undo is unavailable for this entry.", changes: [] },
    { audit_id: "a2", ok: true, error: null, changes: [{ field: "retired", current: true, restored: false }] },
  ]);
});
it("surfaces database errors", async () => {
  mocks.rpc.mockResolvedValue({ error: new Error("Unavailable") }); await expect(withUndoPlans([entry("a1")])).rejects.toThrow("Unavailable");
});
