import "@testing-library/jest-dom/vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { ProductHistory } from "./ProductHistory";
import type { HistoryEntry } from "@/lib/types";

const mocks = vi.hoisted(() => ({ undo: vi.fn(), refresh: vi.fn() }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: mocks.refresh }) }));
vi.mock("@/app/undo-actions", () => ({ undoChangeAction: mocks.undo }));
afterEach(cleanup);
beforeEach(() => { vi.resetAllMocks(); mocks.undo.mockResolvedValue({ ok: true }); });
const created_at = "2026-11-30T12:00:00Z";
const revision: HistoryEntry = { id: "a1", action: "revise_ingredients", actor: "Reviewer", reason: "Corrected formula", created_at, before: { ingredient_ids: ["i1", "i2"] }, after: { ingredient_ids: ["i2", "i1"] }, undoes_id: null,
  undo: { audit_id: "a1", ok: true, error: null, changes: [{ field: "ingredient_ids", current: ["i2", "i1"], restored: ["i1", "i2"] }] } };

it("renders actor, action, date, reason and readable ordered snapshots", () => {
  render(<ProductHistory history={[revision]} />);
  expect(screen.getByText(/Reviewer · Revised ingredients/)).toBeInTheDocument();
  for (const text of [new Date(created_at).toLocaleString(), "Corrected formula", "Before", "After", "i1 → i2", "i2 → i1"]) expect(screen.getByText(text)).toBeInTheDocument();
});
it("renders empty history", () => {
  render(<ProductHistory history={[]} />); expect(screen.getByText("No product history yet.")).toBeInTheDocument();
});
it("previews what undo will change and requires a reason and confirmation", async () => {
  render(<ProductHistory history={[revision]} />);
  fireEvent.click(screen.getByRole("button", { name: "Undo…" }));
  const preview = screen.getByLabelText("Undo preview");
  expect(preview).toHaveTextContent("Ingredient IDs (in order)Now: i2 → i1After undo: i1 → i2");
  const button = screen.getByRole("button", { name: "Undo change" }); expect(button).toBeDisabled();
  fireEvent.change(screen.getByLabelText("Undo reason (at least 10 characters)"), { target: { value: "Formula was right before" } }); expect(button).toBeDisabled();
  fireEvent.click(screen.getByLabelText("Confirm undo")); expect(button).toBeEnabled();
  fireEvent.click(button);
  await waitFor(() => expect(mocks.refresh).toHaveBeenCalled());
  expect(mocks.undo).toHaveBeenCalledWith("a1", "Formula was right before", true);
});
it("keeps the form open with the refusal when the database rejects the undo", async () => {
  mocks.undo.mockResolvedValue({ ok: false, error: "A later change to this product is in the way. Undo the newer change first." });
  render(<ProductHistory history={[revision]} />);
  fireEvent.click(screen.getByRole("button", { name: "Undo…" }));
  fireEvent.change(screen.getByLabelText("Undo reason (at least 10 characters)"), { target: { value: "Formula was right before" } }); fireEvent.click(screen.getByLabelText("Confirm undo"));
  fireEvent.click(screen.getByRole("button", { name: "Undo change" }));
  expect(await screen.findByRole("alert")).toHaveTextContent("A later change to this product is in the way.");
  expect(screen.getByLabelText("Confirm undo")).not.toBeChecked(); expect(mocks.refresh).not.toHaveBeenCalled();
});
it("disables undo with the reason when it is unsafe or blocked and labels undo entries", () => {
  const undoEntry: HistoryEntry = { ...revision, id: "u1", action: "undo", undoes_id: "a1", reason: "Formula was right before", undo: { audit_id: "u1", ok: false, error: "An undo cannot itself be undone. Make the change again instead.", changes: [] } };
  const blocked: HistoryEntry = { ...revision, undo: { audit_id: "a1", ok: false, error: "This change has already been undone.", changes: [] } };
  render(<ProductHistory history={[undoEntry, blocked]} />);
  const buttons = screen.getAllByRole("button", { name: "Undo" });
  for (const button of buttons) expect(button).toBeDisabled();
  expect(buttons[1]).toHaveAccessibleDescription("This change has already been undone.");
  expect(screen.getByText("An undo cannot itself be undone. Make the change again instead.")).toBeInTheDocument();
  expect(screen.getByText(`Reviewer · Undid revised ingredients from ${new Date(created_at).toLocaleString()}`, { exact: false })).toBeInTheDocument();
});
