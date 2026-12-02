import { readFileSync } from "node:fs";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { getIngredientReviewDetail } from "./data";

const mocks = vi.hoisted(() => ({ session: vi.fn(), client: vi.fn(), from: vi.fn(), rpc: vi.fn(), notFound: vi.fn() }));
vi.mock("server-only", () => ({}));
vi.mock("@/lib/auth", () => ({ requireCuratorSession: mocks.session }));
vi.mock("@/lib/supabase", () => ({ serviceClient: mocks.client }));
vi.mock("next/navigation", () => ({ notFound: mocks.notFound }));

const records: Record<string, unknown> = {
  ingredients: { id: "one", inci_name: "Wax" },
  ingredient_enrichment_queue: { review_reason: "low", proposal: { rating: "neutral" } },
  ingredient_information: null,
  ingredient_writeups: null,
};
const filters = vi.fn();
const selections = vi.fn();
function setup(overrides: Record<string, unknown> = {}, error: unknown = null) {
  mocks.from.mockImplementation((table: string) => {
    const query = {
      select: (columns: string) => { selections(table, columns); return query; },
      eq: (key: string, value: string) => { filters(table, key, value); return query; },
      maybeSingle: async () => ({ data: table in overrides ? overrides[table] : records[table], error }),
    };
    return query;
  });
}
beforeEach(() => {
  vi.resetAllMocks();
  mocks.session.mockResolvedValue({});
  mocks.client.mockReturnValue({ from: mocks.from, rpc: mocks.rpc });
  mocks.rpc.mockResolvedValue({ data: ["humectant"], error: null });
  mocks.notFound.mockImplementation(() => { throw new Error("NOT_FOUND"); });
  setup();
});
describe("getIngredientReviewDetail", () => {
  it("loads pending reviews and the SQL catalog after authenticating", async () => {
    expect(await getIngredientReviewDetail("one")).toEqual({
      pendingReview: true, ingredient: records.ingredients, reason: "low", proposal: { rating: "neutral" },
      information: null, writeup: null, allowedFunctions: ["humectant"],
    });
    expect(mocks.session.mock.invocationCallOrder[0]).toBeLessThan(mocks.client.mock.invocationCallOrder[0]);
    expect(filters).toHaveBeenCalledWith("ingredient_enrichment_queue", "status", "pending_human");
    expect(mocks.rpc).toHaveBeenCalledWith("ingredient_function_catalog");
  });
  it("returns notFound when the ingredient is missing", async () => {
    setup({ ingredients: null });
    await expect(getIngredientReviewDetail("one")).rejects.toThrow("NOT_FOUND");
  });
  it("loads ingredients outside the queue as a workspace", async () => {
    setup({ ingredient_enrichment_queue: null });
    expect(await getIngredientReviewDetail("one")).toMatchObject({ pendingReview: false, reason: null, proposal: null });
    expect(mocks.notFound).not.toHaveBeenCalled();
  });
  it("loads ingredient information using the available database columns", async () => {
    const information = {
      rating: "neutral", functions: ["humectant"], cosing_information: { description: "Wax" },
    };
    setup({ ingredient_information: information });
    const detail = await getIngredientReviewDetail("one");
    expect(selections).toHaveBeenCalledWith("ingredient_information", "*");
    expect(detail.information).toEqual(information);
    expect(filters).toHaveBeenCalledWith("ingredient_information", "ingredient_id", "one");
  });
  it("does not access data if authentication fails", async () => {
    mocks.session.mockRejectedValue(new Error("unauthorized"));
    await expect(getIngredientReviewDetail("one")).rejects.toThrow("unauthorized");
    expect(mocks.client).not.toHaveBeenCalled();
  });
  it("surfaces database errors instead of treating them as missing records", async () => {
    setup({}, new Error("unavailable"));
    await expect(getIngredientReviewDetail("one")).rejects.toThrow("unavailable");
  });
});

describe("ingredient review schema", () => {
  it.each(["app/ingredients/[id]/page.tsx", "lib/types.ts", "lib/data.ts"])(
    "%s does not reference the retired information column", (file) => {
      expect(readFileSync(file, "utf8")).not.toContain("additional_information");
    },
  );
});
