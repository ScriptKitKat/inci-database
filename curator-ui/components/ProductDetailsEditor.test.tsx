import "@testing-library/jest-dom/vitest";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { ProductDetailsEditor } from "./ProductDetailsEditor";
import type { RecentlyAddedProductDetail } from "@/lib/types";

const mocks = vi.hoisted(() => ({ update: vi.fn(), refresh: vi.fn() }));
vi.mock("@/app/actions", () => ({ updateProductDetailsAction: mocks.update }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: mocks.refresh }) }));
const product: RecentlyAddedProductDetail = {
  id: "p1", name: "Serum", brand: "Brand", brandId: "b1", published: true, addedAt: "2026-11-30", ingredientCount: 0,
  source: "Unknown", submissionId: null, shortDescription: "Original description", rawIngredientText: null, ingredients: [],
};
const brands = [{ id: "b1", name: "Brand" }, { id: "b2", name: "Other brand" }];
beforeEach(() => { vi.resetAllMocks(); mocks.update.mockResolvedValue({ ok: true }); });
afterEach(cleanup);
function edit() {
  render(<ProductDetailsEditor product={product} brands={brands} />);
  fireEvent.click(screen.getByRole("button", { name: "Edit product details" }));
}
it("edits existing product details and refreshes on success", async () => {
  edit();
  expect(screen.getByLabelText("Product name")).toHaveValue("Serum");
  expect(screen.getByLabelText("Brand")).toHaveValue("b1");
  fireEvent.change(screen.getByLabelText("Product name"), { target: { value: "New serum" } });
  fireEvent.change(screen.getByLabelText("Brand"), { target: { value: "b2" } });
  fireEvent.change(screen.getByLabelText("Short description"), { target: { value: "New description" } });
  fireEvent.click(screen.getByRole("button", { name: "Save details" }));
  await waitFor(() => expect(mocks.update).toHaveBeenCalledWith("p1", { name: "New serum", brandId: "b2", shortDescription: "New description" }));
  expect(await screen.findByRole("status")).toHaveTextContent("Product details saved."); expect(mocks.refresh).toHaveBeenCalled();
  expect(screen.queryByLabelText("Product name")).not.toBeInTheDocument();
});
it("cancel discards edits", () => {
  edit(); fireEvent.change(screen.getByLabelText("Product name"), { target: { value: "Discard" } });
  fireEvent.change(screen.getByLabelText("Brand"), { target: { value: "b2" } });
  fireEvent.click(screen.getByRole("button", { name: "Cancel details" }));
  fireEvent.click(screen.getByRole("button", { name: "Edit product details" }));
  expect(screen.getByLabelText("Product name")).toHaveValue("Serum"); expect(screen.getByLabelText("Brand")).toHaveValue("b1"); expect(mocks.update).not.toHaveBeenCalled();
});
it("keeps edits and shows duplicate name errors", async () => {
  mocks.update.mockResolvedValue({ ok: false, error: "another product already has this brand and name" });
  edit(); fireEvent.change(screen.getByLabelText("Product name"), { target: { value: "Duplicate" } });
  fireEvent.click(screen.getByRole("button", { name: "Save details" }));
  expect(await screen.findByRole("alert")).toHaveTextContent("another product already has this brand and name");
  expect(screen.getByLabelText("Product name")).toHaveValue("Duplicate"); expect(mocks.refresh).not.toHaveBeenCalled();
});
it("shows transport errors and allows retry", async () => {
  mocks.update.mockRejectedValue(new Error("offline")); edit(); fireEvent.click(screen.getByRole("button", { name: "Save details" }));
  expect(await screen.findByRole("alert")).toHaveTextContent("Could not save product. Try again.");
  expect(screen.getByRole("button", { name: "Save details" })).toBeEnabled();
});
