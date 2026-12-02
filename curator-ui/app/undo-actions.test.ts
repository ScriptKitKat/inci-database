import { beforeEach, expect, it, vi } from "vitest";
import { undoChangeAction } from "./undo-actions";

const mocks = vi.hoisted(() => ({ session: vi.fn(), client: vi.fn(), rpc: vi.fn(), revalidate: vi.fn() }));
vi.mock("server-only", () => ({}));
vi.mock("@/lib/auth", () => ({ requireCuratorSession: mocks.session }));
vi.mock("@/lib/supabase", () => ({ serviceClient: mocks.client }));
vi.mock("next/cache", () => ({ revalidatePath: mocks.revalidate }));
beforeEach(() => {
  vi.resetAllMocks(); mocks.session.mockResolvedValue({ displayName: "Reviewer" });
  mocks.client.mockReturnValue({ rpc: mocks.rpc }); mocks.rpc.mockResolvedValue({ data: "u1", error: null });
});

it("undoes with server attribution and a trimmed reason, then refreshes curator pages", async () => {
  expect(await undoChangeAction("a1", " Pulled back by mistake ", true)).toEqual({ ok: true });
  expect(mocks.rpc).toHaveBeenCalledWith("undo_curator_change", { p_audit_id: "a1", p_actor: "Reviewer", p_reason: "Pulled back by mistake" });
  for (const path of ["/", "/ingredients", "/functions", "/brands", "/products", "/products/recent"]) expect(mocks.revalidate).toHaveBeenCalledWith(path);
  expect(mocks.revalidate).toHaveBeenCalledWith("/products/recent/[id]", "page");
});
it.each([[" short ", true, "Enter at least 10 characters."], ["Pulled back by mistake", false, "Confirm the undo first."]])("gates undo %s", async (reason, confirmed, error) => {
  expect(await undoChangeAction("a1", String(reason), Boolean(confirmed))).toEqual({ ok: false, error }); expect(mocks.rpc).not.toHaveBeenCalled();
});
it("returns refusals from the database without refreshing", async () => {
  mocks.rpc.mockResolvedValue({ error: { message: "A later change to this product is in the way. Undo the newer change first." } });
  expect(await undoChangeAction("a1", "Pulled back by mistake", true)).toEqual({ ok: false, error: "A later change to this product is in the way. Undo the newer change first." });
  expect(mocks.revalidate).not.toHaveBeenCalled();
});
it("authenticates before accessing the database", async () => {
  mocks.session.mockRejectedValue(new Error("unauthorized")); await expect(undoChangeAction("a1", "Pulled back by mistake", true)).rejects.toThrow("unauthorized"); expect(mocks.client).not.toHaveBeenCalled();
});
