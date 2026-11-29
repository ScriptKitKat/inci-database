import "@testing-library/jest-dom/vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { IngredientReviewForm } from "./IngredientReviewForm";
import type { IngredientReviewDetail } from "@/lib/types";

const actions = vi.hoisted(() => ({ publish: vi.fn(), retry: vi.fn(), skip: vi.fn() }));
vi.mock("@/app/actions", () => ({
  publishIngredientReviewAction: actions.publish,
  retryIngredientReviewAction: actions.retry,
  skipIngredientReviewAction: actions.skip,
}));
afterEach(() => { cleanup(); vi.resetAllMocks(); });

const detail: IngredientReviewDetail = {
  ingredient: { id: "one", inci_name: "Wax" }, reason: "low", allowedFunctions: ["humectant", "emollient"],
  proposal: { rating: "wowza", functions: ["emollient"], quick_facts: [], summary: "Proposed", details: null },
  information: { rating: "okie", functions: ["humectant"] },
  writeup: { quick_facts: ["Draft fact"], summary: "Draft summary", details: "Draft details", editorial_metadata: { status: "draft" } },
};

describe("IngredientReviewForm", () => {
  it("prefills each proposal field and falls back to draft values for empty fields", () => {
    render(<IngredientReviewForm detail={detail} />);
    expect(screen.getByLabelText("Rating")).toHaveValue("wowza");
    expect(screen.getByLabelText("Functions")).toHaveValue(["emollient"]);
    expect(screen.getByLabelText("Quick facts (one per line)")).toHaveValue("Draft fact");
    expect(screen.getByLabelText("Summary")).toHaveValue("Proposed");
    expect(screen.getByLabelText("Details")).toHaveValue("Draft details");
  });
  it("handles absent and invalid proposals without losing usable draft fields", () => {
    const { rerender } = render(<IngredientReviewForm detail={{ ...detail, proposal: null }} />);
    expect(screen.getByLabelText("Rating")).toHaveValue("okie");
    rerender(<IngredientReviewForm key="invalid" detail={{ ...detail, proposal: { rating: 5, functions: [3, "invented"], quick_facts: {}, summary: " ", details: {} } }} />);
    expect(screen.getByLabelText("Rating")).toHaveValue("okie");
    expect(screen.getByLabelText("Functions")).toHaveValue(["humectant"]);
    expect(screen.getByLabelText("Summary")).toHaveValue("Draft summary");
  });
  it("publishes a complete writeup with a blank optional rating", async () => {
    actions.publish.mockResolvedValue({ ok: true });
    render(<IngredientReviewForm detail={{ ...detail, proposal: null, information: { rating: null, functions: ["humectant"] } }} />);
    expect(screen.getByLabelText("Rating")).toHaveValue("");
    expect(screen.getByLabelText("Rating")).not.toBeRequired();
    expect(screen.getByText(/Publishing requires functions, quick facts, summary, and details\. Rating is optional\./)).toBeInTheDocument();
    expect(screen.queryByText(/all five fields/)).not.toBeInTheDocument();
    expect(screen.getByRole("option", { name: "Keep current rating or leave unrated" })).toHaveValue("");
    fireEvent.click(screen.getByRole("button", { name: "Approve & publish" }));
    await waitFor(() => expect(actions.publish).toHaveBeenCalledWith("one", {
      rating: null, functions: ["humectant"], quick_facts: ["Draft fact"], summary: "Draft summary", details: "Draft details",
    }));
    expect(screen.queryByRole("alert")).not.toBeInTheDocument();
  });
  it("sends empty fields as empty overrides and renders RPC errors", async () => {
    actions.publish.mockResolvedValue({ ok: false, error: "Incomplete writeup" });
    render(<IngredientReviewForm detail={detail} />);
    fireEvent.change(screen.getByLabelText("Rating"), { target: { value: "" } });
    for (const label of ["Quick facts (one per line)", "Summary", "Details"]) {
      fireEvent.change(screen.getByLabelText(label), { target: { value: " " } });
    }
    const functions = screen.getByLabelText("Functions") as HTMLSelectElement;
    for (const option of functions.options) option.selected = false;
    fireEvent.change(functions);
    fireEvent.click(screen.getByRole("button", { name: "Approve & publish" }));
    await waitFor(() => expect(actions.publish).toHaveBeenCalledWith("one", {
      rating: null, functions: [], quick_facts: [], summary: "", details: "",
    }));
    expect(await screen.findByRole("alert")).toHaveTextContent("Incomplete writeup");
  });
  it.each(["same\nsame", "a\n\nb", "a".repeat(501), Array.from({ length: 11 }, (_, i) => `fact ${i}`).join("\n")])("rejects invalid quick facts", (facts) => {
    render(<IngredientReviewForm detail={detail} />);
    fireEvent.change(screen.getByLabelText("Quick facts (one per line)"), { target: { value: facts } });
    fireEvent.click(screen.getByRole("button", { name: "Approve & publish" }));
    expect(actions.publish).not.toHaveBeenCalled();
    expect(screen.getByRole("alert")).toHaveTextContent("unique, nonblank quick facts");
  });
  it.each([ ["Send back for retry", "retry"], ["Dismiss", "skip"] ] as const)("calls %s for this ingredient", async (label, action) => {
    actions[action].mockResolvedValue({ ok: false, error: "Review changed" });
    render(<IngredientReviewForm detail={detail} />);
    fireEvent.click(screen.getByRole("button", { name: label }));
    await waitFor(() => expect(actions[action]).toHaveBeenCalledWith("one"));
    expect(await screen.findByRole("alert")).toHaveTextContent("Review changed");
  });
});
