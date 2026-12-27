import { beforeEach, describe, expect, it, vi } from "vitest";
import { loadSection, loadWorkspace } from "./data";

const mocks = vi.hoisted(() => ({
  requireCurator: vi.fn(),
  from: vi.fn(),
  signedUrl: vi.fn(),
  publicUrl: vi.fn(),
}));

vi.mock("server-only", () => ({}));
vi.mock("./session", () => ({ requireCurator: mocks.requireCurator }));

const rows: Record<string, Record<string, unknown>[]> = {};
const requests: {
  table: string;
  columns: string;
  orders: string[];
  offset: number;
}[] = [];

beforeEach(() => {
  vi.clearAllMocks();
  for (const key of Object.keys(rows)) delete rows[key];
  requests.length = 0;
  mocks.from.mockImplementation((table: string) => ({
    select(columns: string) {
      const orders: string[] = [];
      const filters: [string, unknown][] = [];
      return {
        eq(column: string, value: unknown) {
          filters.push([column, value]);
          return this;
        },
        order(column: string) {
          orders.push(column);
          return this;
        },
        async range(offset: number, end: number) {
          requests.push({ table, columns, orders, offset });
          return {
            data: (rows[table] ?? [])
              .filter((row) =>
                filters.every(([column, value]) => row[column] === value),
              )
              .slice(offset, end + 1)
              .map((row) =>
                Object.fromEntries(
                  columns.split(",").map((key) => [key, row[key]]),
                ),
              ),
            error: null,
          };
        },
      };
    },
  }));
  mocks.requireCurator.mockResolvedValue({
    client: {
      from: mocks.from,
      storage: {
        from: () => ({
          createSignedUrl: mocks.signedUrl,
          getPublicUrl: mocks.publicUrl,
        }),
      },
    },
  });
});

describe("section data boundaries", () => {
  it("does not fetch or serialize catalog, audit or photo data for submission navigation", async () => {
    rows.submissions = [
      {
        id: "submission",
        status: "ready",
        raw_ingredient_text: "large private input",
      },
    ];
    rows.audit_log = [{ before: "large history" }];
    const data = await loadSection("submissions");
    expect(Object.keys(data).sort()).toEqual([
      "submission_jobs",
      "submissions",
    ]);
    expect(data.submissions[0]).toMatchObject({
      id: "submission",
      status: "ready",
    });
    expect(JSON.stringify(data)).not.toContain("large");
    expect(requests.map((request) => request.table).sort()).toEqual([
      "submission_jobs",
      "submissions",
    ]);
    expect(mocks.signedUrl).not.toHaveBeenCalled();
    expect(mocks.requireCurator).toHaveBeenCalled();
  });

  it("keeps all brand rows across the PostgREST page limit without loading unrelated tables", async () => {
    rows.brands = Array.from({ length: 1001 }, (_, index) => ({
      id: String(index),
      name: `Brand ${index}`,
      website: null,
    }));
    const data = await loadSection("brands");
    expect(data.brands).toHaveLength(1001);
    expect(data.brands[1000].name).toBe("Brand 1000");
    expect(
      requests
        .filter((request) => request.table === "brands")
        .map((request) => request.offset),
    ).toEqual([0, 1000]);
    expect(new Set(requests.map((request) => request.table))).toEqual(
      new Set(["brands", "products"]),
    );
  });

  it("preserves evidence URLs, complete audit snapshots, undo metadata and photo URLs for editors", async () => {
    rows.sources = [
      { id: "source", url: "https://example.com/evidence", title: "Evidence" },
    ];
    rows.audit_log = [
      {
        id: "old",
        created_at: "2026-01-01",
        before: { name: "Before" },
        after: { name: "After" },
        payload: { reverted_audit_id: "change" },
      },
      {
        id: "new",
        created_at: "2026-02-01",
        before: null,
        after: null,
        payload: {},
      },
    ];
    rows.submission_photos = [
      {
        submission_id: "submission",
        storage_path: "private.jpg",
        sort_order: 0,
      },
    ];
    rows.product_images = [
      {
        id: "image",
        product_id: "product",
        storage_path: "public.jpg",
        sort_order: 0,
      },
    ];
    mocks.signedUrl.mockResolvedValue({
      data: { signedUrl: "signed-photo" },
      error: null,
    });
    mocks.publicUrl.mockReturnValue({ data: { publicUrl: "public-photo" } });
    const data = await loadWorkspace();
    expect(data.sources[0].url).toBe("https://example.com/evidence");
    expect(data.audit_log.map((row) => row.id)).toEqual(["new", "old"]);
    expect(data.audit_log[1]).toMatchObject({
      before: { name: "Before" },
      after: { name: "After" },
      payload: { reverted_audit_id: "change" },
    });
    expect(data.submission_photos[0].url).toBe("signed-photo");
    expect(data.product_images[0].url).toBe("public-photo");
    expect(mocks.signedUrl).toHaveBeenCalledWith("private.jpg", 3600);
    expect(
      requests.find((request) => request.table === "submission_tokens")?.orders,
    ).toEqual(["submission_id", "position"]);
  });

  it("keeps cached CosIng evidence while excluding unrelated audit history from verification lists", async () => {
    rows.audit_log = [
      {
        id: "lookup",
        entity_type: "cosing_lookup",
        created_at: "2026-01-01",
        after: { name: "Aqua", result: { ref_no: "123" } },
      },
      {
        id: "edit",
        entity_type: "ingredient",
        created_at: "2026-01-02",
        before: { summary: "large unrelated history" },
      },
    ];
    const data = await loadSection("to-verify");
    expect(data.audit_log.map((row) => row.id)).toEqual(["lookup"]);
    expect(data.audit_log[0].after).toEqual({
      name: "Aqua",
      result: { ref_no: "123" },
    });
    expect(JSON.stringify(data)).not.toContain("large unrelated history");
  });

  it("requires curator authorization before starting any data read", async () => {
    mocks.requireCurator.mockRejectedValue(new Error("unauthorized"));
    await expect(loadSection("brands")).rejects.toThrow("unauthorized");
    expect(mocks.from).not.toHaveBeenCalled();
  });
});
