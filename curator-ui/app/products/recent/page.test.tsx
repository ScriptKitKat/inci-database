import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import RecentProductsPage from "./page";
import RecentProductPage from "./[id]/page";
import { getRecentlyAddedProductDetail, getRecentlyAddedProducts } from "@/lib/data";

vi.mock("@/lib/data", () => ({ getProductBrands: vi.fn().mockResolvedValue([]), getProductHistory: vi.fn().mockResolvedValue([]), getRecentlyAddedProducts: vi.fn(), getRecentlyAddedProductDetail: vi.fn() }));
vi.mock("@/app/undo-actions", () => ({ undoChangeAction: vi.fn() }));
afterEach(cleanup);
vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: vi.fn() }) }));
vi.mock("@/app/actions", () => ({ reviseProductIngredientsAction: vi.fn(), unpublishProductAction: vi.fn() }));
const product = { brandId: "b1", published: true, id: "p1", name: "Catalog serum", brand: "Catalog brand", addedAt: "2026-11-29T12:00:00Z", ingredientCount: 2, source: "Auto-approved by pipeline" as const, submissionId: "s1" };

describe("Recently added products", () => {
  it("renders catalog rows, sources, dates, navigation, and pagination", async () => {
    vi.mocked(getRecentlyAddedProducts).mockResolvedValue({ products: [product, { ...product, id: "p2", published: false, source: "Curator-approved" }], page: 2, hasNextPage: true });
    render(await RecentProductsPage({ searchParams: Promise.resolve({ page: "2" }) }));
    expect(getRecentlyAddedProducts).toHaveBeenCalledWith("2");
    expect(screen.getByRole("heading", { name: "Recently added products" })).toBeTruthy();
    expect(screen.getByText("Auto-approved by pipeline")).toBeTruthy();
    expect(screen.getByText("Curator-approved")).toBeTruthy();
    expect(screen.getByText("Pulled back / not published")).toBeTruthy();
    expect(screen.getAllByText(new Date(product.addedAt).toLocaleString())).toHaveLength(2);
    for (const [name, href] of [["Products", "/products"], ["Review queue", "/"], ["Recently added", "/products/recent"], ["Next page", "/products/recent?page=3"], ["Previous page", "/products/recent?page=1"]]) {
      expect(screen.getByRole("link", { name }).getAttribute("href")).toBe(href);
    }
    expect(screen.getAllByRole("link", { name: "Catalog serum" })[0].getAttribute("href")).toBe("/products/recent/p1");
    expect(screen.getAllByRole("link", { name: "View submission" })[0].getAttribute("href")).toBe("/submissions/s1");
  });
  it("renders an empty first page without pagination links", async () => {
    vi.mocked(getRecentlyAddedProducts).mockResolvedValue({ products: [], page: 1, hasNextPage: false });
    render(await RecentProductsPage({ searchParams: Promise.resolve({}) }));
    expect(screen.getByText("No recently added products on this page.")).toBeTruthy();
    expect(screen.queryByRole("link", { name: "Next page" })).toBeNull();
    expect(screen.queryByRole("link", { name: "Previous page" })).toBeNull();
  });
});

describe("Recently added product detail", () => {
  it("shows stored ingredients and the original label directly below for comparison", async () => {
    vi.mocked(getRecentlyAddedProductDetail).mockResolvedValue({ ...product, shortDescription: "A serum", rawIngredientText: "Water, Wax", ingredients: [
      { id: "pi1", ingredientId: "i1", position: 1, name: "Water", rating: "neutral", functions: ["solvent"] },
      { id: "pi2", ingredientId: "i2", position: 2, name: "Wax", rating: null, functions: null },
    ] });
    render(await RecentProductPage({ params: Promise.resolve({ id: "p1" }) }));
    expect(getRecentlyAddedProductDetail).toHaveBeenCalledWith("p1");
    for (const text of ["Catalog serum", "Catalog brand", "A serum", "Auto-approved by pipeline", "Stored ingredients", "Water", "Wax", "neutral", "solvent", "Original submitted label", "Water, Wax"]) {
      expect(screen.getByText(text)).toBeTruthy();
    }
    expect(screen.getAllByRole("row")).toHaveLength(3);
    expect(screen.getByRole("link", { name: "← Recently added products" }).getAttribute("href")).toBe("/products/recent");
    expect(screen.getByRole("link", { name: "View originating submission" }).getAttribute("href")).toBe("/submissions/s1");
    expect(screen.getByRole("link", { name: "Review queue" }).getAttribute("href")).toBe("/");
    expect(screen.queryByRole("button", { name: "Approve" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Reject" })).toBeNull();
    expect(screen.getByRole("button", { name: "Fix ingredients" })).toBeTruthy();
  });
  it.each([null, "", "   "])("makes missing label %s and legacy provenance explicit", async (rawIngredientText) => {
    vi.mocked(getRecentlyAddedProductDetail).mockResolvedValue({ ...product, submissionId: null, source: "Unknown", shortDescription: null, rawIngredientText, ingredients: [] });
    render(await RecentProductPage({ params: Promise.resolve({ id: "p1" }) }));
    for (const text of ["Unknown", "No originating approved submission is available.", "No submitted ingredient label text is available.", "No stored ingredients available."]) expect(screen.getByText(text)).toBeTruthy();
    expect(screen.queryByRole("link", { name: "View originating submission" })).toBeNull();
  });
});
