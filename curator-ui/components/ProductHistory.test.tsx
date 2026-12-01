import "@testing-library/jest-dom/vitest";
import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, expect, it } from "vitest";
import { ProductHistory } from "./ProductHistory";

afterEach(cleanup);
it("renders actor, action, date, reason and readable ordered snapshots", () => {
  const created_at = "2026-11-30T12:00:00Z";
  render(<ProductHistory history={[{ id: "a1", action: "revise_ingredients", actor: "Reviewer", reason: "Corrected formula", created_at, before: { ingredient_ids: ["i1", "i2"] }, after: { ingredient_ids: ["i2", "i1"] } }]} />);
  expect(screen.getByText(/Reviewer · Revised ingredients/)).toBeInTheDocument();
  for (const text of [new Date(created_at).toLocaleString(), "Corrected formula", "Before", "After", "i1 → i2", "i2 → i1"]) expect(screen.getByText(text)).toBeInTheDocument();
});
it("renders empty history", () => {
  render(<ProductHistory history={[]} />); expect(screen.getByText("No product history yet.")).toBeInTheDocument();
});
