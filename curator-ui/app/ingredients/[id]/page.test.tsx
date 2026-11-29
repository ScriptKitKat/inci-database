import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import IngredientPage from "./page";
import { getIngredientReviewDetail } from "@/lib/data";
vi.mock("@/lib/data", () => ({ getIngredientReviewDetail: vi.fn() }));
vi.mock("@/components/IngredientReviewForm", () => ({ IngredientReviewForm: () => <div>Curator edits</div> }));
afterEach(cleanup);
describe("IngredientPage", () => {
  it("shows missing context and proposal clearly", async () => {
    vi.mocked(getIngredientReviewDetail).mockResolvedValue({
      ingredient: { id: "one", inci_name: "Synthetic Wax" }, reason: "enrichment_confidence_below_threshold",
      information: null, proposal: null, writeup: null, allowedFunctions: [],
    });
    render(await IngredientPage({ params: Promise.resolve({ id: "one" }) }));
    expect(getIngredientReviewDetail).toHaveBeenCalledWith("one");
    expect(screen.getByRole("heading", { name: "Synthetic Wax" })).toBeTruthy();
    expect(screen.getByText("enrichment confidence below threshold")).toBeTruthy();
    expect(screen.getByText("No ingredient information or CosIng context available.")).toBeTruthy();
    expect(screen.getByText("No model proposal was stored for this review.")).toBeTruthy();
    expect(screen.getByRole("link").getAttribute("href")).toBe("/");
  });
  it("shows stored proposal fields, draft status, and malformed values safely", async () => {
    vi.mocked(getIngredientReviewDetail).mockResolvedValue({
      ingredient: { id: "one", inci_name: "Iron Oxides" }, reason: "invalid_enrichment_result",
      proposal: { rating: 5, functions: { invalid: true }, quick_facts: ["Proposed fact"], summary: "Proposed summary", details: "Proposed details", confidence: 0.2, rationale: "Uncertain" },
      information: { rating: "okie", functions: ["colorant_opacifying"], cosing_information: { description: "Pigment" } },
      writeup: { quick_facts: ["Draft fact"], summary: "Draft summary", details: "Draft details", editorial_metadata: { status: "draft" } },
      allowedFunctions: ["colorant_opacifying"],
    });
    render(await IngredientPage({ params: Promise.resolve({ id: "one" }) }));
    for (const text of ["5", "Proposed fact", "Proposed summary", "Proposed details", "0.2", "Uncertain", "Draft fact", "Draft summary", "Draft details", "Editorial status: draft"]) {
      expect(screen.getByText(text)).toBeTruthy();
    }
    expect(screen.getByText('{"invalid":true}')).toBeTruthy();
    expect(screen.getByText('{"description":"Pigment"}')).toBeTruthy();
    expect(screen.getByText("No additional information available.")).toBeTruthy();
  });
  it("shows additional information when the database provides it", async () => {
    vi.mocked(getIngredientReviewDetail).mockResolvedValue({
      ingredient: { id: "one", inci_name: "Wax" }, reason: null,
      information: {
        rating: null, functions: null,
        additional_information: { description: "Additional context" },
      },
      proposal: null, writeup: null, allowedFunctions: [],
    });
    render(await IngredientPage({ params: Promise.resolve({ id: "one" }) }));
    expect(screen.getByText('{"description":"Additional context"}')).toBeTruthy();
    expect(screen.queryByText("No additional information available.")).toBeNull();
  });
});
