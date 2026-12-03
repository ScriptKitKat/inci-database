import "@testing-library/jest-dom/vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import ProductsPage from "./page";
import { getProducts } from "@/lib/data";

vi.mock("@/lib/data", () => ({ getProducts: vi.fn() }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: vi.fn() }) }));
vi.mock("@/app/bulk-actions", () => ({ previewBulkAction: vi.fn(), applyBulkAction: vi.fn() }));
afterEach(cleanup);
it("renders all catalog rows, filters, search and navigation preserving query parameters", async () => {
  vi.mocked(getProducts).mockResolvedValue({ products: [{ id: "p1", name: "Legacy serum", brand: "Brand", addedAt: "2026-11-30", published: false }], page: 2, q: "Brand serum", publication: "pulled-back", hasNextPage: true });
  render(await ProductsPage({ searchParams: Promise.resolve({ page: "2", q: "Brand serum", publication: "pulled-back" }) }));
  expect(getProducts).toHaveBeenCalledWith("2", "Brand serum", "pulled-back");
  expect(screen.getByRole("link", { name: "Legacy serum" })).toHaveAttribute("href", "/products/recent/p1");
  expect(screen.getByRole("cell", { name: "Brand" })).toBeInTheDocument(); expect(screen.getByText("Pulled back / not published")).toBeInTheDocument();
  expect(screen.getByText(new Date("2026-11-30").toLocaleString())).toBeInTheDocument();
  expect(screen.getByRole("searchbox")).toHaveValue("Brand serum"); expect(screen.getByLabelText("Publication")).toHaveValue("pulled-back");
  expect(screen.getByLabelText("Select all products on this page")).toBeInTheDocument(); fireEvent.click(screen.getByLabelText("Select Legacy serum"));
  expect(screen.getByRole("option", { name: "Pull back" })).toBeInTheDocument(); expect(screen.getByRole("option", { name: "Republish" })).toBeInTheDocument();
  for (const [name, href] of [["Products", "/products"], ["Review queue", "/"], ["Recently added", "/products/recent"], ["Previous page", "/products?page=1&q=Brand+serum&publication=pulled-back"], ["Next page", "/products?page=3&q=Brand+serum&publication=pulled-back"]]) {
    expect(screen.getByRole("link", { name })).toHaveAttribute("href", href);
  }
});
it("shows a helpful empty state", async () => {
  vi.mocked(getProducts).mockResolvedValue({ products: [], page: 1, q: "", publication: "all", hasNextPage: false });
  render(await ProductsPage({ searchParams: Promise.resolve({}) }));
  expect(screen.getByText("No products match.")).toBeInTheDocument();
  expect(screen.queryByRole("link", { name: "Next page" })).not.toBeInTheDocument(); expect(screen.queryByRole("link", { name: "Previous page" })).not.toBeInTheDocument();
});
