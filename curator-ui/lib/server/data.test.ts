import { beforeEach, describe, expect, it, vi } from "vitest";
import {
  loadSection,
  loadSubmissionDetail,
  loadProductDetail,
  loadBrandDetail,
  loadDraftDetail,
  loadVerifyDetail,
  loadIngredientDetail,
} from "./data";

const mocks = vi.hoisted(() => ({
  requireCurator: vi.fn(),
  from: vi.fn(),
  signedUrls: vi.fn(),
  publicUrl: vi.fn(),
}));

vi.mock("server-only", () => ({}));
vi.mock("next/navigation", () => ({
  notFound: () => {
    throw new Error("not found");
  },
}));
vi.mock("./session", () => ({ requireCurator: mocks.requireCurator }));

type Filter = ["eq" | "in" | "ilike" | "or", string, unknown];
const id = "11111111-1111-4111-8111-111111111111";
const otherId = "22222222-2222-4222-8222-222222222222";
const formulaId = "33333333-3333-4333-8333-333333333333";
const draftId = "44444444-4444-4444-8444-444444444444";

function valueAt(row: Record<string, unknown>, column: string): unknown {
  const [key, nested] = column.split("->>");
  return nested
    ? (row[key] as Record<string, unknown> | null)?.[nested]
    : row[key];
}

function matches(
  row: Record<string, unknown>,
  [kind, column, value]: Filter,
): boolean {
  const actual = valueAt(row, column);
  if (kind === "eq") return actual === value;
  if (kind === "in") return (value as unknown[]).includes(actual);
  if (kind === "ilike") {
    const pattern = String(value)
      .split("%")
      .map((part) => part.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"))
      .join(".*");
    return new RegExp(`^${pattern}$`, "i").test(String(actual));
  }
  return column.split(/,(?![^()]*\))/).some((expression) => {
    const [, key, operation, operand] =
      expression.match(/^(.+)\.(eq|in)\.(.+)$/) ?? [];
    return operation === "in"
      ? matches(row, ["in", key, operand.slice(1, -1).split(",")])
      : matches(row, ["eq", key, operand]);
  });
}

const rows: Record<string, Record<string, unknown>[]> = {};
const requests: {
  table: string;
  columns: string;
  orders: string[];
  offset: number;
  filters: Filter[];
}[] = [];

beforeEach(() => {
  vi.clearAllMocks();
  for (const key of Object.keys(rows)) delete rows[key];
  requests.length = 0;
  mocks.from.mockImplementation((table: string) => ({
    select(columns: string) {
      const orders: string[] = [];
      const filters: Filter[] = [];
      return {
        eq(column: string, value: unknown) {
          filters.push(["eq", column, value]);
          return this;
        },
        in(column: string, values: unknown[]) {
          filters.push(["in", column, values]);
          return this;
        },
        ilike(column: string, pattern: string) {
          filters.push(["ilike", column, pattern]);
          return this;
        },
        or(expression: string) {
          filters.push(["or", expression, null]);
          return this;
        },
        order(column: string) {
          orders.push(column);
          return this;
        },
        async range(offset: number, end: number) {
          requests.push({
            table,
            columns,
            orders: [...orders],
            filters: [...filters],
            offset,
          });
          return {
            data: (rows[table] ?? [])
              .filter((row) => filters.every((filter) => matches(row, filter)))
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
          createSignedUrls: mocks.signedUrls,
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
    expect(mocks.signedUrls).not.toHaveBeenCalled();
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

function seedDetails() {
  rows.submissions = [
    { id, status: "ready", brand_name: "Brand", product_name: "Product" },
    { id: otherId },
  ];
  rows.products = [
    { id, brand_id: id, name: "Product" },
    { id: otherId, brand_id: otherId },
  ];
  rows.brands = [
    { id, name: "Brand" },
    { id: otherId, name: "Other brand" },
  ];
  rows.ingredients = [
    { id, inci_name: "Aqua" },
    { id: otherId, inci_name: "Retinol" },
  ];
  rows.ingredient_aliases = [
    { id: "alias", ingredient_id: otherId, alias: "Vitamin A" },
  ];
  rows.ingredient_drafts = [
    { id: draftId, ingredient_id: id, status: "pending" },
    { id: otherId, ingredient_id: otherId, status: "pending" },
  ];
  rows.product_formulas = [
    { id: formulaId, product_id: id },
    { id: otherId, product_id: otherId },
  ];
  rows.product_ingredients = [
    { formula_id: formulaId, ingredient_id: id },
    { formula_id: otherId, ingredient_id: otherId },
  ];
  rows.submission_tokens = [
    { id: "token", submission_id: id, ingredient_id: id },
    { id: "other token", submission_id: otherId, ingredient_id: otherId },
  ];
  rows.submission_jobs = [{ submission_id: id }, { submission_id: otherId }];
  rows.submission_photos = [
    { submission_id: id, storage_path: "front.jpg", sort_order: 0 },
    { submission_id: id, storage_path: "label.jpg", sort_order: 1 },
    { submission_id: otherId, storage_path: "unrelated.jpg", sort_order: 0 },
  ];
  rows.product_images = [
    { id: "image", product_id: id, storage_path: "public.jpg" },
    { id: "other image", product_id: otherId },
  ];
  mocks.signedUrls.mockResolvedValue({
    data: [
      { path: "label.jpg", signedUrl: "signed-label" },
      { path: "front.jpg", signedUrl: "signed-front" },
    ],
    error: null,
  });
  mocks.publicUrl.mockReturnValue({ data: { publicUrl: "public-photo" } });
}

function requestFor(table: string) {
  const request = requests.find((request) => request.table === table);
  expect(request).toBeDefined();
  return request!;
}

const detailLoaders = [
  loadSubmissionDetail,
  loadProductDetail,
  loadBrandDetail,
  loadDraftDetail,
  loadVerifyDetail,
  loadIngredientDetail,
];

it("loads only submission review tables and signs only the selected submission's photos in one batch", async () => {
  seedDetails();
  rows.audit_log = [
    {
      id: "suggestion",
      entity_id: id,
      action: "suggest_duplicate",
      after: { product_id: otherId },
      created_at: "2026-01-01",
    },
    { id: "unrelated", entity_id: otherId },
  ];
  const data = await loadSubmissionDetail(id);
  expect(requests.map((request) => request.table).sort()).toEqual([
    "audit_log",
    "brands",
    "ingredient_aliases",
    "ingredients",
    "products",
    "submission_jobs",
    "submission_photos",
    "submission_tokens",
    "submissions",
  ]);
  for (const table of [
    "submission_tokens",
    "submission_jobs",
    "submission_photos",
  ])
    expect(requestFor(table).filters).toEqual([["eq", "submission_id", id]]);
  expect(requestFor("submissions").filters).toEqual([["eq", "id", id]]);
  expect(requestFor("audit_log").filters).toEqual([["eq", "entity_id", id]]);
  expect(data.submissions.map((row) => row.id)).toEqual([id]);
  expect(data.submission_tokens.map((row) => row.id)).toEqual(["token"]);
  expect(data.audit_log[0].after).toEqual({ product_id: otherId });
  expect(data.products).toHaveLength(2);
  expect(data.ingredients).toHaveLength(2);
  expect(data.ingredient_aliases[0].alias).toBe("Vitamin A");
  expect(mocks.signedUrls).toHaveBeenCalledExactlyOnceWith(
    ["front.jpg", "label.jpg"],
    3600,
  );
  expect(data.submission_photos.map((photo) => photo.url)).toEqual([
    "signed-front",
    "signed-label",
  ]);
  expect(requestFor("submission_tokens").orders).toEqual([
    "submission_id",
    "position",
  ]);
  expect(mocks.publicUrl).not.toHaveBeenCalled();
});

it.each([
  { data: null, error: { message: "Storage unavailable" } },
  {
    data: [{ path: "front.jpg", signedUrl: "ignored" }],
    error: { message: "Partial failure" },
  },
  { data: [{ path: "front.jpg", error: "Missing object" }], error: null },
])("keeps submissions reviewable when signing fails: %j", async (result) => {
  seedDetails();
  mocks.signedUrls.mockResolvedValue(result);
  const data = await loadSubmissionDetail(id);
  expect(data.submission_photos.map((photo) => photo.url)).toEqual([
    null,
    null,
  ]);
  expect(data.submissions[0].status).toBe("ready");
  expect(data.submission_tokens).toHaveLength(1);
  expect(mocks.signedUrls).toHaveBeenCalledTimes(1);
});

it("keeps successful photos when another item lacks a signed URL", async () => {
  seedDetails();
  mocks.signedUrls.mockResolvedValue({
    data: [
      { path: "front.jpg", signedUrl: "signed-front" },
      { path: "label.jpg", error: "Not found" },
    ],
    error: null,
  });
  const data = await loadSubmissionDetail(id);
  expect(data.submission_photos.map((photo) => photo.url)).toEqual([
    "signed-front",
    null,
  ]);
});

it("skips Storage entirely when the selected submission has no photos", async () => {
  seedDetails();
  rows.submission_photos = [
    { submission_id: otherId, storage_path: "unrelated.jpg" },
  ];
  expect((await loadSubmissionDetail(id)).submission_photos).toEqual([]);
  expect(mocks.signedUrls).not.toHaveBeenCalled();
});

it.each([
  loadProductDetail,
  loadBrandDetail,
  loadDraftDetail,
  loadVerifyDetail,
  loadIngredientDetail,
])("never loads submission photos or signs Storage for %s", async (load) => {
  seedDetails();
  await load(load === loadDraftDetail ? draftId : id);
  expect(
    requests.some((request) => request.table === "submission_photos"),
  ).toBe(false);
  expect(mocks.signedUrls).not.toHaveBeenCalled();
});

it("scopes products, formulas, formula items, public images and activity to one product", async () => {
  seedDetails();
  const data = await loadProductDetail(id);
  expect(requests).toHaveLength(8);
  expect(Object.keys(data).sort()).toEqual([
    "audit_log",
    "brands",
    "ingredient_aliases",
    "ingredients",
    "product_formulas",
    "product_images",
    "product_ingredients",
    "products",
  ]);
  expect(requestFor("products").filters).toEqual([["eq", "id", id]]);
  expect(requestFor("product_formulas").filters).toEqual([
    ["eq", "product_id", id],
  ]);
  expect(requestFor("product_ingredients").filters).toEqual([
    ["in", "formula_id", [formulaId]],
  ]);
  expect(requestFor("product_images").filters).toEqual([
    ["eq", "product_id", id],
  ]);
  expect(requestFor("audit_log").filters).toEqual([["eq", "entity_id", id]]);
  expect(data.product_images.map((photo) => photo.url)).toEqual([
    "public-photo",
  ]);
  expect(mocks.publicUrl).toHaveBeenCalledExactlyOnceWith("public.jpg");
});

it("loads only the selected brand, its products and its activity", async () => {
  seedDetails();
  const data = await loadBrandDetail(id);
  expect(Object.keys(data).sort()).toEqual(["audit_log", "brands", "products"]);
  expect(requests).toHaveLength(3);
  expect(requestFor("brands").filters).toEqual([["eq", "id", id]]);
  expect(requestFor("products").filters).toEqual([["eq", "brand_id", id]]);
  expect(requestFor("audit_log").filters).toEqual([["eq", "entity_id", id]]);
});

it("loads only the selected pending draft and the catalogs its editor uses", async () => {
  seedDetails();
  const data = await loadDraftDetail(draftId);
  expect(requests).toHaveLength(4);
  expect(Object.keys(data).sort()).toEqual([
    "functions",
    "ingredient_aliases",
    "ingredient_drafts",
    "ingredients",
  ]);
  expect(requestFor("ingredient_drafts").filters).toEqual([
    ["eq", "id", draftId],
    ["eq", "status", "pending"],
  ]);
  expect(data.ingredient_drafts.map((draft) => draft.id)).toEqual([draftId]);
});

it("filters verification children and both sides of references and interactions, preserving matching CosIng evidence", async () => {
  seedDetails();
  const children = [
    "ingredient_profiles",
    "ingredient_drafts",
    "ingredient_notes",
    "ingredient_warnings",
    "ingredient_regulations",
    "ingredient_eu_annex_entries",
    "ingredient_regulatory_flags",
    "ingredient_sources",
    "ingredient_functions",
    "ingredient_tags",
    "product_ingredients",
  ];
  for (const table of children.filter(
    (table) => !["ingredient_drafts", "product_ingredients"].includes(table),
  ))
    rows[table] = [{ ingredient_id: id }, { ingredient_id: otherId }];
  rows.ingredient_interactions = [
    { id: "a", ingredient_a_id: id, ingredient_b_id: otherId },
    { id: "b", ingredient_a_id: otherId, ingredient_b_id: id },
    { id: "unrelated", ingredient_a_id: otherId, ingredient_b_id: otherId },
  ];
  rows.submission_tokens.push({
    id: "suggested",
    submission_id: id,
    suggested_ingredient_id: id,
  });
  rows.sources = [
    { id: "source", url: "https://example.com/evidence", title: "Evidence" },
  ];
  rows.audit_log = [
    {
      id: "lookup",
      entity_type: "cosing_lookup",
      entity_id: otherId,
      after: { name: "  AQUA  ", result: { ref_no: "123" } },
      created_at: "2026-01-01",
    },
    {
      id: "not-exact",
      entity_type: "cosing_lookup",
      after: { name: "Aqua extract" },
      created_at: "2026-01-02",
    },
    {
      id: "other",
      entity_type: "cosing_lookup",
      after: { name: "Retinol" },
      created_at: "2026-01-02",
    },
    {
      id: "edit",
      entity_type: "ingredient",
      entity_id: id,
      created_at: "2026-01-02",
    },
  ];
  const data = await loadVerifyDetail(id);
  expect(requests).toHaveLength(22);
  expect(Object.keys(data)).toHaveLength(22);
  for (const table of children) {
    expect(requestFor(table).filters).toEqual([["eq", "ingredient_id", id]]);
    expect(data[table as keyof typeof data]).toHaveLength(1);
  }
  expect(requestFor("ingredient_interactions").filters).toEqual([
    ["or", `ingredient_a_id.eq.${id},ingredient_b_id.eq.${id}`, null],
  ]);
  expect(requestFor("submission_tokens").filters).toEqual([
    ["or", `ingredient_id.eq.${id},suggested_ingredient_id.eq.${id}`, null],
  ]);
  expect(requestFor("ingredient_eu_annex_entries").orders).toEqual(["ingredient_id", "annex", "reference_no"]);
  expect(requestFor("ingredient_regulatory_flags").orders).toEqual(["ingredient_id", "source", "reference_key"]);
  expect(data.ingredient_interactions.map((row) => row.id)).toEqual(["a", "b"]);
  expect(data.submission_tokens.map((row) => row.id)).toEqual([
    "token",
    "suggested",
  ]);
  expect(requestFor("product_formulas").filters).toEqual([
    ["in", "id", [formulaId]],
  ]);
  expect(requestFor("products").filters).toEqual([["in", "id", [id]]]);
  expect(requestFor("submissions").filters).toEqual([["in", "id", [id]]]);
  expect(requestFor("audit_log").filters).toEqual([
    ["eq", "entity_type", "cosing_lookup"],
    ["ilike", "after->>name", "%Aqua%"],
  ]);
  expect(data.audit_log.map((row) => row.id)).toEqual(["lookup"]);
  expect(data.audit_log[0].after?.result).toEqual({ ref_no: "123" });
  expect(data.sources[0].url).toBe("https://example.com/evidence");
});

it("keeps scoped ingredient activity including removed children, draft history and reverse interactions", async () => {
  seedDetails();
  rows.audit_log = [
    {
      id: "direct",
      entity_type: "ingredient",
      entity_id: id,
      created_at: "2026-01-01",
    },
    {
      id: "removed",
      entity_type: "ingredient_note",
      entity_id: otherId,
      before: { ingredient_id: id },
      created_at: "2026-01-02",
    },
    {
      id: "draft",
      entity_type: "ingredient_draft",
      entity_id: draftId,
      created_at: "2026-01-03",
    },
    {
      id: "reverse",
      entity_type: "ingredient_interaction",
      entity_id: otherId,
      after: { ingredient_b_id: id },
      created_at: "2026-01-04",
    },
    {
      id: "unrelated",
      entity_type: "ingredient",
      entity_id: otherId,
      created_at: "2026-01-05",
    },
  ];
  const data = await loadIngredientDetail(id);
  expect(requests).toHaveLength(23);
  expect(data.audit_log.map((row) => row.id)).toEqual([
    "reverse",
    "draft",
    "removed",
    "direct",
  ]);
  expect(
    requests.filter((request) => request.table === "audit_log"),
  ).toHaveLength(2);
});

it("skips queries for empty related ID sets", async () => {
  seedDetails();
  rows.product_ingredients = [];
  rows.submission_tokens = [];
  const data = await loadVerifyDetail(id);
  expect(data.product_formulas).toEqual([]);
  expect(data.products).toEqual([]);
  expect(data.submissions).toEqual([]);
  expect(requests).toHaveLength(19);
  expect(
    requests.some((request) =>
      ["product_formulas", "products", "submissions"].includes(request.table),
    ),
  ).toBe(false);
});

it("preserves pagination for catalogs and scoped child rows", async () => {
  seedDetails();
  rows.ingredients = Array.from({ length: 1001 }, (_, index) => ({
    id: index === 0 ? id : String(index),
    inci_name: `Ingredient ${index}`,
  }));
  rows.submission_tokens = Array.from({ length: 1001 }, (_, index) => ({
    id: String(index),
    submission_id: id,
  }));
  const data = await loadSubmissionDetail(id);
  expect(data.ingredients).toHaveLength(1001);
  expect(data.submission_tokens).toHaveLength(1001);
  for (const table of ["ingredients", "submission_tokens"])
    expect(
      requests
        .filter((request) => request.table === table)
        .map((request) => request.offset),
    ).toEqual([0, 1000]);
  expect(
    requests
      .filter((request) => request.table === "submission_tokens")
      .every((request) =>
        request.filters.some(
          (filter) => filter[1] === "submission_id" && filter[2] === id,
        ),
      ),
  ).toBe(true);
});

it.each(detailLoaders)(
  "rejects malformed IDs before any database reads for %s",
  async (load) => {
    await expect(load(`${id},ingredient_a_id.neq.null`)).rejects.toThrow(
      "not found",
    );
    expect(mocks.from).not.toHaveBeenCalled();
    expect(mocks.signedUrls).not.toHaveBeenCalled();
  },
);

it.each(detailLoaders)(
  "returns not found for missing records for %s",
  async (load) => {
    await expect(load(id)).rejects.toThrow("not found");
  },
);

it.each(detailLoaders)(
  "requires curator authorization for %s",
  async (load) => {
    mocks.requireCurator.mockRejectedValue(new Error("unauthorized"));
    await expect(load(id)).rejects.toThrow("unauthorized");
    expect(mocks.from).not.toHaveBeenCalled();
  },
);
