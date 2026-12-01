import "@testing-library/jest-dom/vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { IngredientReviewForm } from "./IngredientReviewForm";
import type { IngredientReviewDetail } from "@/lib/types";

const actions = vi.hoisted(() => ({ publish: vi.fn(), retry: vi.fn(), skip: vi.fn(), addFunction: vi.fn() }));
vi.mock("@/app/actions", () => ({
  addIngredientFunctionAction: actions.addFunction,
  publishIngredientReviewAction: actions.publish,
  retryIngredientReviewAction: actions.retry,
  skipIngredientReviewAction: actions.skip,
}));
afterEach(() => { cleanup(); vi.resetAllMocks(); });

const detail: IngredientReviewDetail = {
  pendingReview: true, ingredient: { id: "one", inci_name: "Wax" }, reason: "low", allowedFunctions: ["humectant", "emollient", "colorant_opacifying"],
  proposal: { rating: "wowza", functions: ["emollient"], quick_facts: [], summary: "Proposed", details: null },
  information: { rating: "neutral", functions: ["humectant"] },
  writeup: { quick_facts: ["Draft fact"], summary: "Draft summary", details: "Draft details", editorial_metadata: { status: "draft" } },
};

describe("IngredientReviewForm", () => {
  it.each([
    ["ew_ew", "Ew ew"], ["neutral", "Neutral"], ["goodie", "Goodie"], ["wowza", "Wowza"],
  ] as const)("prefills and publishes %s from the proposal and dropdown", async (rating, label) => {
    actions.publish.mockResolvedValue({ ok: true });
    render(<IngredientReviewForm detail={{ ...detail, proposal: { ...detail.proposal, rating } }} />);
    const select = screen.getByLabelText("Rating");
    expect(select).toHaveValue(rating);
    expect(within(select).getAllByRole("option")).toHaveLength(5);
    expect(within(select).getByRole("option", { name: label })).toHaveValue(rating);
    fireEvent.change(select, { target: { value: "" } });
    fireEvent.change(select, { target: { value: rating } });
    fireEvent.click(screen.getByRole("button", { name: "Approve & publish" }));
    await waitFor(() => expect(actions.publish).toHaveBeenCalledWith("one", expect.objectContaining({ rating })));
  });
  it("adds and selects a new catalog function without publishing", async () => {
    actions.addFunction.mockResolvedValue({ ok: true, function: "skin_barrier_support" });
    actions.publish.mockResolvedValue({ ok: true });
    render(<IngredientReviewForm detail={detail} />);
    fireEvent.change(screen.getByLabelText("Add function"), { target: { value: " Skin-Barrier  Support " } });
    fireEvent.click(screen.getByRole("button", { name: "Add function" }));
    expect(actions.addFunction).toHaveBeenCalledWith("one", " Skin-Barrier  Support ");
    expect(await screen.findByRole("checkbox", { name: "skin barrier support" })).toBeChecked();
    expect(screen.getByLabelText("Add function")).toHaveValue("");
    expect(actions.publish).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("checkbox", { name: "humectant" }));
    expect(screen.getByRole("checkbox", { name: "humectant" })).toBeChecked();
    fireEvent.click(screen.getByRole("button", { name: "Approve & publish" }));
    await waitFor(() => expect(actions.publish).toHaveBeenCalledWith("one", expect.objectContaining({
      functions: ["emollient", "skin_barrier_support", "humectant"],
    })));
  });
  it("selects an existing function without adding a duplicate checkbox", async () => {
    actions.addFunction.mockResolvedValue({ ok: true, function: "humectant" });
    render(<IngredientReviewForm detail={detail} />);
    fireEvent.change(screen.getByLabelText("Add function"), { target: { value: "Humectant" } });
    fireEvent.keyDown(screen.getByLabelText("Add function"), { key: "Enter" });
    await waitFor(() => expect(screen.getByRole("checkbox", { name: "humectant" })).toBeChecked());
    expect(screen.getAllByRole("checkbox")).toHaveLength(detail.allowedFunctions.length);
    expect(actions.publish).not.toHaveBeenCalled();
  });
  it("shows add errors and preserves the catalog and input", async () => {
    actions.addFunction.mockResolvedValue({ ok: false, error: "Invalid function name" });
    render(<IngredientReviewForm detail={detail} />);
    fireEvent.change(screen.getByLabelText("Add function"), { target: { value: "Bad!" } });
    fireEvent.click(screen.getByRole("button", { name: "Add function" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("Invalid function name");
    expect(screen.getByLabelText("Add function")).toHaveValue("Bad!");
    expect(screen.getAllByRole("checkbox")).toHaveLength(detail.allowedFunctions.length);
  });
  it("prefills each proposal field and falls back to draft values for empty fields", () => {
    render(<IngredientReviewForm detail={detail} />);
    expect(screen.getByLabelText("Rating")).toHaveValue("wowza");
    const functions = within(screen.getByRole("group", { name: "Functions" }));
    expect(functions.getAllByRole("checkbox").map((checkbox) => (checkbox as HTMLInputElement).value)).toEqual(detail.allowedFunctions);
    expect(functions.getByRole("checkbox", { name: "humectant" })).not.toBeChecked();
    expect(functions.getByRole("checkbox", { name: "emollient" })).toBeChecked();
    expect(functions.getByRole("checkbox", { name: "colorant opacifying" })).not.toBeChecked();
    expect(screen.getByLabelText("Quick facts (one per line)")).toHaveValue("Draft fact");
    expect(screen.getByLabelText("Summary")).toHaveValue("Proposed");
    expect(screen.getByLabelText("Details")).toHaveValue("Draft details");
  });
  it("handles absent and invalid proposals without losing usable draft fields", () => {
    const { rerender } = render(<IngredientReviewForm detail={{ ...detail, proposal: null }} />);
    expect(screen.getByLabelText("Rating")).toHaveValue("neutral");
    expect(screen.getByRole("checkbox", { name: "humectant" })).toBeChecked();
    expect(screen.getByRole("checkbox", { name: "emollient" })).not.toBeChecked();
    rerender(<IngredientReviewForm key="invalid" detail={{ ...detail, proposal: { rating: 5, functions: [3, "invented"], quick_facts: {}, summary: " ", details: {} } }} />);
    expect(screen.getByLabelText("Rating")).toHaveValue("neutral");
    expect(screen.getByRole("checkbox", { name: "humectant" })).toBeChecked();
    expect(screen.getByRole("checkbox", { name: "emollient" })).not.toBeChecked();
    expect(screen.queryByRole("checkbox", { name: "invented" })).not.toBeInTheDocument();
    expect(screen.getByLabelText("Summary")).toHaveValue("Draft summary");
  });
  it("ignores invalid proposal functions alongside valid catalog functions", () => {
    render(<IngredientReviewForm detail={{ ...detail, proposal: { functions: [3, "invented", "emollient"] } }} />);
    expect(screen.getByRole("checkbox", { name: "humectant" })).not.toBeChecked();
    expect(screen.getByRole("checkbox", { name: "emollient" })).toBeChecked();
    expect(screen.getAllByRole("checkbox")).toHaveLength(detail.allowedFunctions.length);
    expect(screen.queryByRole("checkbox", { name: "invented" })).not.toBeInTheDocument();
  });
  it("associates labels with unique checkbox ids that stay stable on rerender", () => {
    const { rerender } = render(<><IngredientReviewForm detail={detail} /><IngredientReviewForm detail={detail} /></>);
    const checkboxes = screen.getAllByRole("checkbox");
    const ids = checkboxes.map((checkbox) => checkbox.id);
    expect(new Set(ids).size).toBe(checkboxes.length);
    for (const checkbox of checkboxes) {
      expect(checkbox.id).not.toBe("");
      expect((checkbox as HTMLInputElement).labels?.[0]).toHaveAttribute("for", checkbox.id);
      expect(checkbox).toHaveProperty("tabIndex", 0);
    }
    rerender(<><IngredientReviewForm detail={detail} /><IngredientReviewForm detail={detail} /></>);
    expect(screen.getAllByRole("checkbox").map((checkbox) => checkbox.id)).toEqual(ids);
  });
  it("publishes catalog slugs after checking and unchecking functions", async () => {
    actions.publish.mockResolvedValue({ ok: true });
    render(<IngredientReviewForm detail={detail} />);
    fireEvent.click(screen.getByRole("checkbox", { name: "humectant" }));
    fireEvent.click(screen.getByRole("checkbox", { name: "emollient" }));
    fireEvent.click(screen.getByRole("checkbox", { name: "colorant opacifying" }));
    expect(screen.getByRole("checkbox", { name: "humectant" })).toBeChecked();
    expect(screen.getByRole("checkbox", { name: "emollient" })).not.toBeChecked();
    expect(screen.getByRole("checkbox", { name: "colorant opacifying" })).toBeChecked();
    fireEvent.click(screen.getByRole("button", { name: "Approve & publish" }));
    await waitFor(() => expect(actions.publish).toHaveBeenCalledWith("one", {
      rating: "wowza", functions: ["humectant", "colorant_opacifying"], quick_facts: ["Draft fact"], summary: "Proposed", details: "Draft details",
    }));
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
    for (const checkbox of screen.getAllByRole("checkbox", { checked: true })) fireEvent.click(checkbox);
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
