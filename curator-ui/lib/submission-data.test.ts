import { beforeEach, describe, expect, it, vi } from "vitest";
import { getQueue, getSubmissionPhotos } from "./data";

const mocks = vi.hoisted(() => ({ session: vi.fn(), client: vi.fn(), from: vi.fn(), bucket: vi.fn(), sign: vi.fn() }));
vi.mock("server-only", () => ({}));
vi.mock("@/lib/auth", () => ({ requireCuratorSession: mocks.session }));
vi.mock("@/lib/supabase", () => ({ serviceClient: mocks.client }));
vi.mock("next/navigation", () => ({ notFound: vi.fn() }));
const calls = vi.fn();
const label = "30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000a/label.jpg";
const front = "30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-00000000000a/front.jpg";

beforeEach(() => {
  vi.resetAllMocks();
  mocks.session.mockResolvedValue({});
  mocks.client.mockReturnValue({ from: mocks.from, storage: { from: mocks.bucket } });
  mocks.bucket.mockReturnValue({ createSignedUrl: mocks.sign });
  mocks.sign.mockImplementation(async (path: string) => ({ data: { signedUrl: `https://signed.test/${path}` }, error: null }));
  mocks.from.mockImplementation((table: string) => {
    const records: Record<string, unknown> = {
      product_submissions: [{ id: "s1", brand_name: "Acme", product_name: "Toner", created_at: "2026-12-11T12:00:00Z", verification: {}, source: "scan" }],
      submission_tokens: [],
      submission_audit: [],
    };
    const result = { data: records[table], error: null };
    const methods = Object.fromEntries(["select", "eq", "in", "order"].map((method) => [method, (...args: unknown[]) => { calls(table, method, ...args); return query; }]));
    const query = { ...methods, then: (resolve: (value: unknown) => unknown) => Promise.resolve(result).then(resolve) };
    return query;
  });
});

describe("submission photos", () => {
  it("authenticates first and signs both photos for ten minutes on the private bucket", async () => {
    const photos = await getSubmissionPhotos({ label_photo_path: label, front_photo_path: front });
    expect(mocks.session.mock.invocationCallOrder[0]).toBeLessThan(mocks.client.mock.invocationCallOrder[0]);
    expect(mocks.bucket).toHaveBeenCalledWith("product-submission-photos");
    expect(mocks.sign.mock.calls).toEqual([[label, 600], [front, 600]]);
    expect(photos).toEqual([
      { label: "Ingredient label", url: `https://signed.test/${label}` },
      { label: "Front of pack", url: `https://signed.test/${front}` },
    ]);
  });

  it("returns no photos without touching storage when the submission has none", async () => {
    expect(await getSubmissionPhotos({ label_photo_path: null, front_photo_path: null })).toEqual([]);
    expect(mocks.client).not.toHaveBeenCalled();
  });

  it("marks a photo unavailable when storage cannot sign it", async () => {
    mocks.sign.mockImplementation(async (path: string) => path === front
      ? { data: null, error: new Error("Object not found") }
      : { data: { signedUrl: "https://signed.test/label" }, error: null });
    expect(await getSubmissionPhotos({ label_photo_path: label, front_photo_path: front })).toEqual([
      { label: "Ingredient label", url: "https://signed.test/label" },
      { label: "Front of pack", url: null },
    ]);
  });

  it("requires a curator session before signing", async () => {
    mocks.session.mockRejectedValue(new Error("NEXT_REDIRECT"));
    await expect(getSubmissionPhotos({ label_photo_path: label, front_photo_path: front })).rejects.toThrow("NEXT_REDIRECT");
    expect(mocks.sign).not.toHaveBeenCalled();
  });
});

describe("review queue", () => {
  it("loads the submission source so scans can be badged", async () => {
    const queue = await getQueue();
    expect(calls).toHaveBeenCalledWith("product_submissions", "select", "id, brand_name, product_name, created_at, verification, source");
    expect(queue[0]).toMatchObject({ id: "s1", source: "scan" });
  });
});
