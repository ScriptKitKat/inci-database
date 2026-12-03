import "@testing-library/jest-dom/vitest";
import { cleanup, fireEvent, render, screen, within } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import BrandsPage from "./brands/page";
import FunctionsPage from "./functions/page";
import { getCleanupCatalog } from "@/lib/cleanup-data";

vi.mock("@/lib/cleanup-data", () => ({ getCleanupCatalog: vi.fn() }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: vi.fn(), push: vi.fn() }) }));
vi.mock("@/app/bulk-actions", () => ({ previewBulkAction: vi.fn(), applyBulkAction: vi.fn() }));
vi.mock("@/app/undo-actions", () => ({ undoChangeAction: vi.fn() }));
vi.mock("@/app/cleanup-actions", () => ({ previewCleanupAction: vi.fn(), applyCleanupAction: vi.fn(), updateBrandAction: vi.fn(), searchMergeIngredientsAction: vi.fn() }));
afterEach(cleanup);
const history = { id: "a1", entity_id: "b1", action: "update", actor: "Reviewer", before: { name: "Old" }, after: { name: "Brand one" }, reason: "Brand renamed", created_at: "2026-12-02T12:00:00Z", undoes_id: null,
  undo: { audit_id: "a1", ok: true, error: null, changes: [{ field: "name", current: "Brand one", restored: "Old" }] } };

it("lets curators select brands and merge them into an active survivor, with undo on each history", async () => {
  vi.mocked(getCleanupCatalog).mockResolvedValue({ functions: [], history: [history], brands: [
    { id: "b1", name: "Brand one", slug: "brand-one", retired: false, merged_into_id: null, usage: 2 },
    { id: "b2", name: "Brand two", slug: "brand-two", retired: true, merged_into_id: "b1", usage: 0 }] });
  render(await BrandsPage());
  expect(getCleanupCatalog).toHaveBeenCalledWith("brand");
  fireEvent.click(screen.getByLabelText("Select Brand two")); expect(screen.getByText("1 selected")).toBeInTheDocument();
  expect(screen.getByRole("option", { name: "Merge into survivor" })).toBeInTheDocument();
  expect(within(screen.getByLabelText("Survivor")).getAllByRole("option").map((option) => option.textContent)).toEqual(["Choose survivor", "Brand one"]);
  expect(screen.getAllByRole("button", { name: "Undo…" })).toHaveLength(1);
});
it("lets curators select functions for retire, restore or merge", async () => {
  vi.mocked(getCleanupCatalog).mockResolvedValue({ brands: [], history: [], functions: [
    { id: "f1", slug: "humectant", retired: false, merged_into_slug: null, usage: 4 },
    { id: "f2", slug: "old_function", retired: true, merged_into_slug: null, usage: 0 }] });
  render(await FunctionsPage());
  expect(getCleanupCatalog).toHaveBeenCalledWith("ingredient_function");
  fireEvent.click(screen.getByLabelText("Select all functions")); expect(screen.getByText("2 selected")).toBeInTheDocument();
  expect(within(screen.getByLabelText("Action")).getAllByRole("option").map((option) => option.textContent)).toEqual(["Retire", "Restore", "Merge into survivor"]);
  fireEvent.change(screen.getByLabelText("Action"), { target: { value: "merge" } });
  expect(within(screen.getByLabelText("Survivor")).getAllByRole("option").map((option) => option.textContent)).toEqual(["Choose survivor", "humectant"]);
});
