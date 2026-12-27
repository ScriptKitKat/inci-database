import { beforeEach, expect, it, vi } from "vitest";
import { createSubmissionDraft } from "./controller";
import { parseDraftBatch, type SubmissionDraft } from "./payload";

const initial: SubmissionDraft = {
  brand: { name: "Brand" },
  productName: "Cream",
  barcode: "",
  tokens: [],
};
beforeEach(() => window.localStorage.clear());
it("shares in-flight work and drains edits made while saving", async () => {
  let finish!: (value: object) => void;
  const send = vi
    .fn()
    .mockImplementationOnce(
      () =>
        new Promise((resolve) => {
          finish = resolve;
        }),
    )
    .mockResolvedValue({});
  const draft = createSubmissionDraft("one", initial, send);
  draft.update({ ...initial, productName: "First" });
  const first = draft.flush();
  await Promise.resolve();
  draft.update({ ...initial, productName: "Latest" });
  const second = draft.flush();
  finish({});
  await Promise.all([first, second]);
  expect(send).toHaveBeenCalledTimes(2);
  expect(send.mock.calls.map(([batch]) => batch.revision)).toEqual([1, 2]);
  expect(send.mock.calls[1][0].draft.productName).toBe("Latest");
  expect(draft.getSnapshot().dirty).toBe(false);
});
it("retains and restores failed drafts and retries the same revision", async () => {
  const send = vi
    .fn()
    .mockResolvedValueOnce({ error: "offline" })
    .mockResolvedValue({});
  const draft = createSubmissionDraft("one", initial, send);
  draft.update({ ...initial, productName: "Retained" });
  expect(await draft.flush()).toBe(false);
  expect(draft.getSnapshot()).toMatchObject({
    dirty: true,
    error: "offline",
    draft: { productName: "Retained" },
  });
  const recovered = createSubmissionDraft("one", initial, send);
  recovered.restore();
  expect(recovered.getSnapshot().draft.productName).toBe("Retained");
  await recovered.flush();
  expect(send.mock.calls[0]).toEqual(send.mock.calls[1]);
  expect(window.localStorage.length).toBe(0);
});
it("waits for saving before approval and deduplicates approval lifecycle events", async () => {
  const send = vi.fn().mockResolvedValue({});
  const draft = createSubmissionDraft("one", initial, send);
  draft.update({ ...initial, productName: "Changed" });
  await Promise.all([draft.flush(), draft.flush(true), draft.flush()]);
  expect(send.mock.calls.map(([, approve]) => approve)).toEqual([false, true]);
  send.mockClear();
  await Promise.all([draft.flush(true), draft.flush(true), draft.flush()]);
  expect(send).toHaveBeenCalledTimes(1);
});
it("rejects malformed batches and cross-row duplicate ids", () => {
  const token = {
    id: "87000000-0000-0000-0000-000000000001",
    raw_text: "Water",
    position: 0,
    resolution: "new",
    ingredient_id: null,
    is_optional: false,
  };
  const batch = {
    clientId: crypto.randomUUID(),
    revision: 1,
    draft: { ...initial, tokens: [token] },
  };
  expect(parseDraftBatch(batch)).toEqual(batch);
  expect(() => parseDraftBatch({ ...batch, revision: -1 })).toThrow();
  expect(() =>
    parseDraftBatch({
      ...batch,
      draft: { ...initial, tokens: [token, { ...token, position: 1 }] },
    }),
  ).toThrow();
  expect(() =>
    parseDraftBatch({
      ...batch,
      draft: { ...initial, tokens: [{ ...token, position: 3 }] },
    }),
  ).toThrow();
});

it("preserves local edits across server refreshes and refreshes clean drafts", async () => {
  const draft = createSubmissionDraft(
    "one",
    initial,
    vi.fn().mockResolvedValue({}),
  );
  draft.update({ ...initial, productName: "Local" });
  draft.refresh({ ...initial, productName: "Incoming" });
  expect(draft.getSnapshot().draft.productName).toBe("Local");
  await draft.flush();
  draft.refresh({ ...initial, productName: "Saved elsewhere" });
  expect(draft.getSnapshot().draft.productName).toBe("Saved elsewhere");
});
