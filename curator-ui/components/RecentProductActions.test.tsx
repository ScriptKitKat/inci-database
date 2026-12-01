import "@testing-library/jest-dom/vitest";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { RecentProductActions } from "./RecentProductActions";
import type { RecentlyAddedProductDetail } from "@/lib/types";

const mocks = vi.hoisted(() => ({ republish: vi.fn(), hide: vi.fn(), revise: vi.fn(), refresh: vi.fn() }));
vi.mock("@/app/actions", () => ({ republishProductAction: mocks.republish, unpublishProductAction: mocks.hide, reviseProductIngredientsAction: mocks.revise }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: mocks.refresh }) }));
const product: RecentlyAddedProductDetail = {
  brandId: "b1", id: "p1", name: "Serum", brand: "Brand", published: true, addedAt: "2026-11-30", ingredientCount: 3,
  source: "Unknown", submissionId: null, shortDescription: null, rawIngredientText: "Water, Wax, Oil",
  ingredients: ["Water", "Wax", "Oil"].map((name, i) => ({ id: `pi${i}`, ingredientId: `i${i}`, name, position: i + 1, rating: null, functions: null })),
};
beforeEach(() => {
  vi.resetAllMocks();
  mocks.republish.mockResolvedValue({ ok: true });
  mocks.hide.mockResolvedValue({ ok: true });
  mocks.revise.mockResolvedValue({ ok: true });
  HTMLDialogElement.prototype.showModal = function () { this.setAttribute("open", ""); };
});
afterEach(() => { cleanup(); vi.unstubAllGlobals(); });

it("requires a reason and confirmation, then hides pull-back controls on success", async () => {
  render(<RecentProductActions product={product} />);
  const button = screen.getByRole("button", { name: "Pull back" });
  expect(button).toBeDisabled();
  fireEvent.change(screen.getByRole("textbox"), { target: { value: "Incorrect ingredient matches" } });
  expect(button).toBeDisabled();
  fireEvent.click(screen.getByRole("checkbox"));
  fireEvent.click(button);
  await waitFor(() => expect(screen.getByText(/Pulled back \/ not published/)).toBeInTheDocument());
  expect(mocks.hide).toHaveBeenCalledWith("p1", "Incorrect ingredient matches");
  expect(mocks.refresh).toHaveBeenCalled();
  expect(screen.queryByRole("button", { name: "Pull back" })).not.toBeInTheDocument();
});
it("supports reorder, remove, and catalog swap with the full ordered payload", async () => {
  const fetcher = vi.fn().mockResolvedValue({ ok: true, json: async () => [{ id: "i9", inci_name: "Glycerin" }] });
  vi.stubGlobal("fetch", fetcher);
  render(<RecentProductActions product={{ ...product, published: false }} />);
  expect(screen.queryByRole("button", { name: "Pull back" })).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button", { name: "Fix ingredients" }));
  expect(screen.queryByRole("table")).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button", { name: "Move Wax up" }));
  fireEvent.click(screen.getByRole("button", { name: "Remove Oil" }));
  fireEvent.click(screen.getByRole("button", { name: "Swap Water" }));
  fireEvent.change(screen.getByRole("combobox"), { target: { value: "Gly" } });
  fireEvent.click(await screen.findByRole("option", { name: "Glycerin" }));
  fireEvent.click(await screen.findByRole("button", { name: "Confirm match" }));
  fireEvent.click(screen.getByRole("button", { name: "Save ingredients" }));
  await waitFor(() => expect(mocks.revise).toHaveBeenCalledWith("p1", ["i1", "i9"]));
  expect(fetcher).toHaveBeenCalledWith("/api/ingredients?q=Gly", expect.objectContaining({ cache: "no-store" }));
  await waitFor(() => expect(screen.getByRole("status")).toHaveTextContent("Ingredients saved."));
  expect(mocks.refresh).toHaveBeenCalled();
});
it("keeps edits and shows RPC errors; cancel discards edits and cannot remove the last ingredient", async () => {
  mocks.revise.mockResolvedValue({ ok: false, error: "Duplicate formula" });
  render(<RecentProductActions product={product} />);
  fireEvent.click(screen.getByRole("button", { name: "Fix ingredients" }));
  fireEvent.click(screen.getByRole("button", { name: "Remove Oil" }));
  fireEvent.click(screen.getByRole("button", { name: "Remove Wax" }));
  expect(screen.getByRole("button", { name: "Remove Water" })).toBeDisabled();
  fireEvent.click(screen.getByRole("button", { name: "Save ingredients" }));
  expect(await screen.findByRole("alert")).toHaveTextContent("Duplicate formula");
  expect(mocks.refresh).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button", { name: "Cancel editing" }));
  fireEvent.click(screen.getByRole("button", { name: "Fix ingredients" }));
  expect(screen.getByRole("button", { name: "Remove Oil" })).toBeEnabled();
});

it("republishes only after a long reason and explicit confirmation, then offers pull back", async () => {
  render(<RecentProductActions product={{ ...product, published: false }} />);
  const button = screen.getByRole("button", { name: "Republish" });
  expect(button).toBeDisabled();
  fireEvent.change(screen.getByRole("textbox"), { target: { value: "Corrected ingredient matches" } });
  expect(button).toBeDisabled(); fireEvent.click(screen.getByRole("checkbox")); fireEvent.click(button);
  await waitFor(() => expect(mocks.republish).toHaveBeenCalledWith("p1", "Corrected ingredient matches"));
  expect(await screen.findByRole("status")).toHaveTextContent("Product republished");
  expect(screen.queryByRole("button", { name: "Republish" })).not.toBeInTheDocument();
  expect(screen.getByRole("button", { name: "Pull back" })).toBeDisabled(); expect(mocks.refresh).toHaveBeenCalled();
});
it("shows republish RPC errors and keeps the product pulled back", async () => {
  mocks.republish.mockResolvedValue({ ok: false, error: "Database refused" });
  render(<RecentProductActions product={{ ...product, published: false }} />);
  fireEvent.change(screen.getByRole("textbox"), { target: { value: "Corrected ingredient matches" } });
  fireEvent.click(screen.getByRole("checkbox")); fireEvent.click(screen.getByRole("button", { name: "Republish" }));
  expect(await screen.findByRole("alert")).toHaveTextContent("Database refused"); expect(mocks.refresh).not.toHaveBeenCalled();
  expect(screen.getByRole("button", { name: "Republish" })).toBeEnabled();
});
