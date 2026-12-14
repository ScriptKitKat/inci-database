import "@testing-library/jest-dom/vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { IngredientWorkspaceEditor } from "./IngredientWorkspaceEditor";
import type { IngredientReviewDetail, IngredientWorkspace } from "@/lib/types";

const mocks = vi.hoisted(() => ({ edit: vi.fn(), addFunction: vi.fn(), refresh: vi.fn() }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: mocks.refresh }) }));
vi.mock("@/app/ingredient-workspace-actions", () => ({ editIngredientAction: mocks.edit }));
vi.mock("@/app/actions", () => ({ addIngredientFunctionAction: mocks.addFunction }));
const detail: IngredientReviewDetail = { pendingReview: false, ingredient: { id: "i1", inci_name: "Wax" }, reason: null, proposal: null, information: { rating: "neutral", functions: ["humectant"] }, writeup: null, allowedFunctions: ["humectant", "emollient"] };
const workspace: IngredientWorkspace = { ingredient: { id: "i1", inci_name: "Wax", slug: "wax", retired: false, retired_reason: null, retired_at: null }, aliases: [], products: [], tags: [], tagCatalog: [], history: [] };
afterEach(cleanup);
beforeEach(() => { vi.resetAllMocks(); mocks.edit.mockResolvedValue({ ok: true }); mocks.addFunction.mockResolvedValue({ ok: true, function: "new_function" }); });
function open(value = workspace) { render(<IngredientWorkspaceEditor detail={detail} workspace={value} />); }
async function saved() { await waitFor(() => expect(mocks.refresh).toHaveBeenCalled()); }
it("shows unused and empty aliases states", () => {
  open(); expect(screen.getByText("No aliases yet.")).toBeTruthy(); expect(screen.getByText("No products use this ingredient.")).toBeTruthy();
});
it("warns about published usage and gates retirement by reason and explicit confirmation", async () => {
  open({ ...workspace, products: [{ id: "p1", name: "Serum", published: true }] });
  expect(screen.getByRole("link", { name: "Serum" }).getAttribute("href")).toBe("/products/recent/p1");
  expect(screen.getByRole("note").textContent).toContain("used in 1 products");
  const button = screen.getByRole("button", { name: "Retire" }); expect(button).toBeDisabled();
  fireEvent.change(screen.getByLabelText("Retire reason (at least 10 characters)"), { target: { value: "Incorrect ingredient" } }); expect(button).toBeDisabled();
  fireEvent.click(screen.getByLabelText("Confirm retiring this ingredient used in 1 products")); expect(button).toBeEnabled();
  fireEvent.change(screen.getByLabelText("Retire reason (at least 10 characters)"), { target: { value: "Corrected retirement reason" } }); expect(button).toBeDisabled();
  fireEvent.click(screen.getByLabelText("Confirm retiring this ingredient used in 1 products")); fireEvent.click(button); await saved();
  expect(mocks.edit).toHaveBeenCalledWith("i1", { kind: "retire", reason: "Corrected retirement reason" });
});
it("restores retired ingredients with reason and confirmation", async () => {
  open({ ...workspace, ingredient: { ...workspace.ingredient, retired: true, retired_reason: "Wrong name" } });
  expect(screen.getByText("Retirement reason: Wrong name")).toBeTruthy(); expect(screen.queryByRole("button", { name: "Retire" })).toBeNull();
  fireEvent.change(screen.getByLabelText("Restore reason (at least 10 characters)"), { target: { value: "Corrected ingredient" } });
  fireEvent.click(screen.getByLabelText("Confirm restoring this ingredient")); fireEvent.click(screen.getByRole("button", { name: "Restore" })); await saved();
  expect(mocks.edit).toHaveBeenCalledWith("i1", { kind: "restore", reason: "Corrected ingredient" });
});
it("requires an unselected keep or drop choice for a trimmed name change", () => {
  open(); const button = screen.getByRole("button", { name: "Save name and slug" });
  fireEvent.change(screen.getByLabelText("INCI name"), { target: { value: " Wax " } }); expect(button).toBeEnabled();
  expect(screen.queryByRole("radio")).toBeNull();
  fireEvent.change(screen.getByLabelText("INCI name"), { target: { value: "New Wax" } }); expect(button).toBeDisabled();
  for (const radio of screen.getAllByRole("radio")) expect(radio).not.toBeChecked();
  fireEvent.click(button); expect(mocks.edit).not.toHaveBeenCalled();
  fireEvent.submit(button.closest("form")!); expect(mocks.edit).not.toHaveBeenCalled();
});
it.each([true, false])("sends the explicit keep choice %s and resets it on another name edit", async (keepPreviousName) => {
  open(); fireEvent.change(screen.getByLabelText("INCI name"), { target: { value: "New Wax" } });
  fireEvent.change(screen.getByLabelText("Slug"), { target: { value: "new-wax" } });
  fireEvent.click(screen.getByRole("radio", { name: keepPreviousName ? /Keep the old name/ : /Drop the old name/ }));
  const button = screen.getByRole("button", { name: "Save name and slug" }); expect(button).toBeEnabled();
  fireEvent.click(button); await saved();
  expect(mocks.edit).toHaveBeenCalledWith("i1", { kind: "rename", name: "New Wax", slug: "new-wax", keepPreviousName });
  fireEvent.change(screen.getByLabelText("INCI name"), { target: { value: "Other Wax" } }); expect(button).toBeDisabled();
});
it("saves a slug change without a keep or drop choice", async () => {
  open(); fireEvent.change(screen.getByLabelText("Slug"), { target: { value: "new-wax" } });
  expect(screen.queryByRole("radio")).toBeNull();
  fireEvent.click(screen.getByRole("button", { name: "Save name and slug" })); await saved();
  expect(mocks.edit).toHaveBeenCalledWith("i1", { kind: "rename", name: "Wax", slug: "new-wax" });
});
it("hides the choice after the saved workspace refreshes", async () => {
  const view = render(<IngredientWorkspaceEditor key="wax" detail={detail} workspace={workspace} />);
  fireEvent.change(screen.getByLabelText("INCI name"), { target: { value: "New Wax" } });
  fireEvent.click(screen.getByRole("radio", { name: /Keep the old name/ }));
  fireEvent.click(screen.getByRole("button", { name: "Save name and slug" })); await saved();
  view.rerender(<IngredientWorkspaceEditor key="new-wax" detail={detail} workspace={{ ...workspace, ingredient: { ...workspace.ingredient, inci_name: "New Wax" } }} />);
  expect(screen.queryByRole("radio")).toBeNull();
  fireEvent.change(screen.getByLabelText("INCI name"), { target: { value: "Other Wax" } });
  for (const radio of screen.getAllByRole("radio")) expect(radio).not.toBeChecked();
});
it("allows clearing rating and functions", async () => {
  open(); fireEvent.change(screen.getByLabelText("Workspace rating"), { target: { value: "" } }); fireEvent.click(screen.getByLabelText("humectant")); fireEvent.click(screen.getByRole("button", { name: "Save rating and functions" })); await saved();
  expect(mocks.edit).toHaveBeenCalledWith("i1", { kind: "information", rating: null, functions: [] });
});
it("adds functions using the existing catalog action", async () => {
  open(); fireEvent.change(screen.getByLabelText("New workspace function"), { target: { value: "New function" } }); fireEvent.click(screen.getByRole("button", { name: "Add workspace function" })); await saved();
  expect(mocks.addFunction).toHaveBeenCalledWith("i1", "New function"); expect(screen.getByLabelText("new function")).toBeChecked();
});
it("saves writeups without publishing", async () => {
  open(); fireEvent.change(screen.getByLabelText("Workspace quick facts (one per line)"), { target: { value: "One\nTwo" } }); fireEvent.change(screen.getByLabelText("Workspace summary"), { target: { value: "Summary" } }); fireEvent.change(screen.getByLabelText("Workspace details"), { target: { value: "Details" } });
  fireEvent.click(screen.getByRole("button", { name: "Save writeups" })); await saved(); expect(mocks.edit).toHaveBeenCalledWith("i1", { kind: "writeup", quickFacts: ["One", "Two"], summary: "Summary", details: "Details" });
});
it("adds and removes aliases with language", async () => {
  open({ ...workspace, aliases: [{ alias: "Old Wax", alias_type: "inci", language: "fr" }] });
  fireEvent.click(screen.getByRole("button", { name: "Remove Old Wax (fr)" })); await saved(); expect(mocks.edit).toHaveBeenCalledWith("i1", { kind: "removeAlias", alias: "Old Wax", language: "fr" });
  fireEvent.change(screen.getByLabelText("Alias"), { target: { value: "New alias" } }); fireEvent.click(screen.getByRole("button", { name: "Add alias" }));
  await waitFor(() => expect(mocks.edit).toHaveBeenCalledWith("i1", { kind: "addAlias", alias: "New alias", aliasType: "synonym", language: "en" }));
});
it.each([false, true])("displays save failure and permits retry (%s)", async (throws) => {
  if (throws) mocks.edit.mockRejectedValue(new Error("offline")); else mocks.edit.mockResolvedValue({ ok: false, error: "Conflict" });
  open(); fireEvent.click(screen.getByRole("button", { name: "Save name and slug" })); expect(await screen.findByRole("alert")).toBeTruthy();
  expect(mocks.refresh).not.toHaveBeenCalled(); expect(screen.getByRole("button", { name: "Save name and slug" })).toBeEnabled();
});
it("displays existing retired functions and prevents readding after removal", () => {
  render(<IngredientWorkspaceEditor workspace={workspace} detail={{ ...detail, information: { rating: null, functions: ["old_slug"] }, allowedFunctions: ["humectant"] }} />);
  const retired = screen.getByLabelText("old slug (retired)"); expect(retired).toBeChecked();
  fireEvent.click(retired); expect(retired).not.toBeChecked(); expect(retired).toBeDisabled();
});
