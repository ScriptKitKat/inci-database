import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import IngredientsPage from "./page";
import { getIngredients } from "@/lib/ingredient-workspace-data";
vi.mock("@/lib/ingredient-workspace-data", () => ({ getIngredients: vi.fn() }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: vi.fn() }) }));
vi.mock("@/app/bulk-actions", () => ({ previewBulkAction: vi.fn(), applyBulkAction: vi.fn() }));
afterEach(cleanup);
it("links active and retired ingredients and preserves page filters", async () => {
  vi.mocked(getIngredients).mockResolvedValue({ ingredients: [{ id: "i1", inci_name: "Wax", retired: true, ingredient_information: { rating: "neutral" }, product_ingredients: [{ count: 2 }] }], page: 2, q: "Wax", state: "retired", hasNextPage: true });
  render(await IngredientsPage({ searchParams: Promise.resolve({ page: "2", q: "Wax", state: "retired" }) }));
  expect(getIngredients).toHaveBeenCalledWith("2", "Wax", "retired"); expect(screen.getByRole("link", { name: "Wax" }).getAttribute("href")).toBe("/ingredients/i1");
  expect(screen.getByRole("link", { name: "Next page" }).getAttribute("href")).toBe("/ingredients?page=3&q=Wax&state=retired"); expect(screen.getByRole("link", { name: "Previous page" })).toBeTruthy();
  expect(screen.getByText("Retired", { selector: "td" })).toBeTruthy(); expect(screen.getByText("neutral")).toBeTruthy();
  expect(screen.getByLabelText("Select all ingredients on this page")).toBeTruthy(); fireEvent.click(screen.getByLabelText("Select Wax"));
  expect(screen.getByRole("option", { name: "Retire" })).toBeTruthy(); expect(screen.getByRole("option", { name: "Restore" })).toBeTruthy();
});
it("shows empty catalog", async () => {
  vi.mocked(getIngredients).mockResolvedValue({ ingredients: [], page: 1, q: "", state: "all", hasNextPage: false });
  render(await IngredientsPage({ searchParams: Promise.resolve({}) })); expect(screen.getByText("No ingredients match.")).toBeTruthy(); expect(screen.queryByRole("link", { name: "Next page" })).toBeNull();
});
