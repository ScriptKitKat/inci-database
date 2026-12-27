import { beforeEach, expect, it, vi } from "vitest";
import { persistSubmissionDraft } from "./submission-draft";
import { POST } from "@/app/api/submissions/[id]/draft/route";
import { approveSubmissionDraft } from "@/app/actions";

const mocks = vi.hoisted(() => ({
  requireCurator: vi.fn(),
  rpc: vi.fn(),
  copy: vi.fn(),
  revalidatePath: vi.fn(),
}));
vi.mock("server-only", () => ({}));
vi.mock("./session", () => ({ requireCurator: mocks.requireCurator }));
vi.mock("next/cache", () => ({ revalidatePath: mocks.revalidatePath }));
const id = "86000000-0000-0000-0000-000000000001";
const payload = {
  clientId: "88000000-0000-0000-0000-000000000001",
  revision: 1,
  draft: {
    brand: { name: "Brand" },
    productName: "Cream",
    barcode: "",
    tokens: [],
  },
};
const context = { params: Promise.resolve({ id }) };
const request = (body: unknown = payload, origin = "http://localhost:3000") =>
  new Request(`http://localhost:3000/api/submissions/${id}/draft`, {
    method: "POST",
    headers: { origin, "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
beforeEach(() => {
  vi.clearAllMocks();
  mocks.requireCurator.mockResolvedValue({
    client: { rpc: mocks.rpc, storage: { from: () => ({ copy: mocks.copy }) } },
  });
  mocks.rpc.mockResolvedValue({ data: null, error: null });
  mocks.copy.mockResolvedValue({ error: null });
});
it("authenticates drafts through the curator session and does not revalidate", async () => {
  const response = await POST(request(), context);
  expect(response.status).toBe(200);
  expect(mocks.requireCurator).toHaveBeenCalledTimes(1);
  expect(mocks.rpc).toHaveBeenCalledExactlyOnceWith("save_submission_draft", {
    p_id: id,
    p_client_id: payload.clientId,
    p_revision: 1,
    p_draft: payload.draft,
    p_approve: false,
  });
  expect(mocks.revalidatePath).not.toHaveBeenCalled();
});
it("rejects cross-origin and malformed requests without applying a batch", async () => {
  expect(
    (await POST(request(payload, "https://other.test"), context)).status,
  ).toBe(403);
  expect(
    (await POST(request({ ...payload, revision: -1 }), context)).status,
  ).toBe(400);
  expect(
    (
      await POST(
        request({
          ...payload,
          draft: { ...payload.draft, productName: "x".repeat(61000) },
        }),
        context,
      )
    ).status,
  ).toBe(400);
  expect(mocks.rpc).not.toHaveBeenCalled();
});
it("never writes when curator authentication fails", async () => {
  mocks.requireCurator.mockRejectedValue(new Error("unauthorized"));
  await expect(POST(request(), context)).rejects.toThrow("unauthorized");
  expect(mocks.rpc).not.toHaveBeenCalled();
});
it("copies photos before one atomic approval RPC and revalidates once", async () => {
  mocks.rpc.mockResolvedValueOnce({
    data: [
      {
        source_bucket: "source",
        source_path: "front.jpg",
        destination_bucket: "destination",
        destination_path: "copy.jpg",
      },
    ],
    error: null,
  });
  await approveSubmissionDraft(id, payload);
  expect(mocks.copy).toHaveBeenCalledWith("front.jpg", "copy.jpg", {
    destinationBucket: "destination",
  });
  expect(mocks.rpc.mock.calls.map(([name]) => name)).toEqual([
    "prepare_submission_photos",
    "save_submission_draft",
  ]);
  expect(mocks.rpc.mock.calls[1][1].p_approve).toBe(true);
  expect(mocks.revalidatePath).toHaveBeenCalledExactlyOnceWith("/", "layout");
});
it("does not save or approve after a photo copy fails", async () => {
  mocks.rpc.mockResolvedValueOnce({
    data: [
      {
        source_bucket: "source",
        source_path: "front.jpg",
        destination_bucket: "destination",
        destination_path: "copy.jpg",
      },
    ],
    error: null,
  });
  mocks.copy.mockResolvedValue({
    error: { message: "copy failed", statusCode: "500" },
  });
  expect(await persistSubmissionDraft(id, payload, true)).toEqual({
    error: "copy failed",
  });
  expect(mocks.rpc).toHaveBeenCalledTimes(1);
  expect(mocks.revalidatePath).not.toHaveBeenCalled();
});
it("returns database failures without revalidating", async () => {
  mocks.rpc
    .mockResolvedValueOnce({ data: [], error: null })
    .mockResolvedValueOnce({
      data: null,
      error: { message: "approval failed" },
    });
  expect(await approveSubmissionDraft(id, payload)).toEqual({
    error: "approval failed",
  });
  expect(mocks.revalidatePath).not.toHaveBeenCalled();
});
