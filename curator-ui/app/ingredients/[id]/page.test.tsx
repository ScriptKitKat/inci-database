import { getMergedIngredient } from "@/lib/cleanup-data";
vi.mock("@/lib/cleanup-data", () => ({ getMergedIngredient: vi.fn().mockResolvedValue(null) }));
vi.mock("@/components/IngredientMerge", () => ({ IngredientMerge: () => <div>Merge ingredient</div> }));
import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import IngredientPage from "./page";
import { getIngredientWorkspace } from "@/lib/ingredient-workspace-data";
import { getIngredientReviewDetail } from "@/lib/data";
vi.mock("@/lib/data", () => ({ getIngredientReviewDetail: vi.fn() }));
vi.mock("@/components/IngredientReviewForm", () => ({ IngredientReviewForm: () => <div>Curator edits</div> }));
vi.mock("@/lib/ingredient-workspace-data", () => ({ getIngredientWorkspace: vi.fn() }));
vi.mock("@/components/IngredientWorkspaceEditor", () => ({ IngredientWorkspaceEditor: () => <div>Ingredient workspace</div> }));
vi.mocked(getIngredientWorkspace).mockResolvedValue({ ingredient: { id: "one", inci_name: "Wax", slug: "wax", retired: false, retired_reason: null, retired_at: null }, aliases: [], products: [], tags: [{ tag: "fragrance_allergen", source: null, origin: "import", review_status: "draft", reviewed_by: null, reviewed_at: null, review_note: null }], tagCatalog: [{ slug: "fragrance_allergen", label: "Fragrance allergen", kind: "watch", active: true }], history: [] });
vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: vi.fn() }) }));
vi.mock("@/app/undo-actions", () => ({ undoChangeAction: vi.fn() }));
vi.mock("@/app/ingredient-workspace-actions", () => ({ editIngredientAction: vi.fn() }));
afterEach(cleanup);
describe("IngredientPage", () => {
  it("renders the workspace for an ingredient without a review", async () => {
    vi.mocked(getIngredientReviewDetail).mockResolvedValue({ pendingReview: false, ingredient: { id: "one", inci_name: "Wax" }, reason: null, proposal: null, information: null, writeup: null, allowedFunctions: [] });
    render(await IngredientPage({ params: Promise.resolve({ id: "one" }) }));
    expect(screen.getByText("Ingredient workspace")).toBeTruthy();
    expect(screen.getByRole("heading", { name: "Tags" })).toBeTruthy();
    expect(screen.getByRole("listitem").textContent).toContain("Fragrance allergen (watch) · Draft · EU list import");
    expect(screen.queryByText("Curator edits")).toBeNull();
    expect(screen.queryByText("Model proposal")).toBeNull();
  });
  it("shows missing context and proposal clearly", async () => {
    vi.mocked(getIngredientReviewDetail).mockResolvedValue({
      pendingReview: true, ingredient: { id: "one", inci_name: "Synthetic Wax" }, reason: "enrichment_confidence_below_threshold",
      information: null, proposal: null, writeup: null, allowedFunctions: [],
    });
    render(await IngredientPage({ params: Promise.resolve({ id: "one" }) }));
    expect(getIngredientReviewDetail).toHaveBeenCalledWith("one");
    expect(screen.getByRole("heading", { name: "Synthetic Wax" })).toBeTruthy();
    expect(screen.getByText("enrichment confidence below threshold")).toBeTruthy();
    expect(screen.getByText("No ingredient information or CosIng context available.")).toBeTruthy();
    expect(screen.getByText("No model proposal was stored for this review.")).toBeTruthy();
    expect(screen.getByRole("link", { name: "← Review queue" }).getAttribute("href")).toBe("/");
  });
  it("shows stored proposal fields, draft status, and malformed values safely", async () => {
    vi.mocked(getIngredientReviewDetail).mockResolvedValue({
      pendingReview: true, ingredient: { id: "one", inci_name: "Iron Oxides" }, reason: "invalid_enrichment_result",
      proposal: { rating: 5, functions: { invalid: true }, quick_facts: ["Proposed fact"], summary: "Proposed summary", details: "Proposed details", confidence: 0.2, rationale: "Uncertain" },
      information: { rating: "neutral", functions: ["colorant_opacifying"], cosing_information: { description: "Pigment" } },
      writeup: { quick_facts: ["Draft fact"], summary: "Draft summary", details: "Draft details", editorial_metadata: { status: "draft" } },
      allowedFunctions: ["colorant_opacifying"],
    });
    render(await IngredientPage({ params: Promise.resolve({ id: "one" }) }));
    for (const text of ["5", "Proposed fact", "Proposed summary", "Proposed details", "0.2", "Uncertain", "Draft fact", "Draft summary", "Draft details", "Editorial status: draft"]) {
      expect(screen.getByText(text)).toBeTruthy();
    }
    expect(screen.getByText('{"invalid":true}')).toBeTruthy();
    expect(screen.getByText('{"description":"Pigment"}')).toBeTruthy();
  });
});

it("shows the survivor and hides edit controls on a merged source", async () => {
  vi.mocked(getMergedIngredient).mockResolvedValueOnce({ id: "survivor", inci_name: "Surviving wax" });
  vi.mocked(getIngredientReviewDetail).mockResolvedValue({ pendingReview: false, ingredient: { id: "one", inci_name: "Wax" }, reason: null, proposal: null, information: null, writeup: null, allowedFunctions: [] });
  render(await IngredientPage({ params: Promise.resolve({ id: "one" }) }));
  expect(screen.getByRole("link", { name: "Surviving wax" }).getAttribute("href")).toBe("/ingredients/survivor");
  expect(screen.queryByText("Ingredient workspace")).toBeNull();
  expect(screen.queryByRole("heading", { name: "Tags" })).toBeNull();
});
