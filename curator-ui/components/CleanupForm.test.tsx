import "@testing-library/jest-dom/vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { CleanupForm } from "./CleanupForm";
import { IngredientMerge } from "./IngredientMerge";
import { FunctionEditor } from "./FunctionEditor";
import { BrandEditor } from "./BrandEditor";

const mocks = vi.hoisted(() => ({ preview: vi.fn(), apply: vi.fn(), search: vi.fn(), update: vi.fn(), push: vi.fn(), refresh: vi.fn() }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: mocks.push, refresh: mocks.refresh }) }));
vi.mock("@/app/cleanup-actions", () => ({ previewCleanupAction: mocks.preview, applyCleanupAction: mocks.apply, searchMergeIngredientsAction: mocks.search, updateBrandAction: mocks.update }));
afterEach(cleanup);
beforeEach(() => {
  vi.resetAllMocks(); mocks.preview.mockResolvedValue({ ok: true, preview: { errors: [], product_lines: [], fields: [], aliases: [], source_name_alias: "Old name" } }); mocks.apply.mockResolvedValue({ ok: true }); mocks.update.mockResolvedValue({ ok: true }); mocks.search.mockResolvedValue({ ok: true, ingredients: [{ id: "t", inci_name: "Survivor" }] });
});
async function preview() { fireEvent.click(screen.getByRole("button", { name: "Preview change" })); await screen.findByLabelText("Change preview"); }
function confirm() { fireEvent.change(screen.getByLabelText("Reason (at least 10 characters)"), { target: { value: "Duplicate ingredient" } }); fireEvent.click(screen.getByLabelText("Confirm this change")); }
it("requires preview, reason and confirmation, then redirects ingredient merge to survivor", async () => {
  const request = { kind: "ingredientMerge", source: "s", target: "t" } as const;
  render(<CleanupForm request={request} />); expect(screen.queryByText("Apply change")).toBeNull(); await preview();
  const button = screen.getByRole("button", { name: "Apply change" }); expect(button).toBeDisabled(); confirm(); expect(button).toBeEnabled();
  fireEvent.change(screen.getByLabelText("Reason (at least 10 characters)"), { target: { value: "Another duplicate ingredient" } }); expect(button).toBeDisabled();
  fireEvent.click(screen.getByLabelText("Confirm this change")); fireEvent.click(button);
  await waitFor(() => expect(mocks.push).toHaveBeenCalledWith("/ingredients/t")); expect(mocks.apply).toHaveBeenCalledWith(request, "Another duplicate ingredient", true, expect.objectContaining({ errors: [] }));
});
it("shows brand name conflicts and blocks application", async () => {
  mocks.preview.mockResolvedValue({ ok: true, preview: { errors: ["Product name conflicts"], conflicts: [{ name: "Cleanser" }] } });
  render(<CleanupForm request={{ kind: "brandMerge", source: "s", target: "t" }} />); await preview(); confirm();
  expect(screen.getByRole("alert")).toHaveTextContent("Product name conflicts"); expect(screen.getByText("Conflicting product: Cleanser")).toBeVisible(); expect(screen.getByRole("button", { name: "Apply change" })).toBeDisabled();
});
it("requires a fresh preview after a stale-state failure", async () => {
  mocks.apply.mockResolvedValue({ ok: false, error: "Preview changed" }); render(<CleanupForm request={{ kind: "ingredientMerge", source: "s", target: "t" }} />);
  await preview(); confirm(); fireEvent.click(screen.getByRole("button", { name: "Apply change" })); await screen.findByText("Preview changed"); expect(screen.queryByRole("button", { name: "Apply change" })).toBeNull(); expect(mocks.push).not.toHaveBeenCalled();
});
it("surfaces preview failures", async () => {
  mocks.preview.mockResolvedValue({ ok: false, error: "Unavailable" }); render(<CleanupForm request={{ kind: "brandMerge", source: "s", target: "t" }} />);
  fireEvent.click(screen.getByRole("button", { name: "Preview change" })); expect(await screen.findByRole("alert")).toHaveTextContent("Unavailable");
});
it("searches for a survivor and resets preview when selection changes", async () => {
  render(<IngredientMerge source="s" />); fireEvent.change(screen.getByLabelText("Search for a surviving ingredient"), { target: { value: "Wax" } }); fireEvent.click(screen.getByRole("button", { name: "Find survivor" }));
  const select = await screen.findByLabelText("Surviving ingredient"); fireEvent.change(select, { target: { value: "t" } }); await preview(); expect(mocks.search).toHaveBeenCalledWith("s", "Wax");
  fireEvent.change(select, { target: { value: "" } }); expect(screen.queryByLabelText("Change preview")).toBeNull();
});
it("offers active function survivors and resets preview on operation changes", async () => {
  const entry = { id: "s", slug: "source", retired: false, merged_into_slug: null, usage: 2 };
  render(<FunctionEditor entry={entry} entries={[entry, { ...entry, id: "t", slug: "target" }, { ...entry, id: "r", slug: "retired", retired: true }]} />);
  fireEvent.change(screen.getByLabelText("Function action"), { target: { value: "merge" } });
  expect(screen.queryByRole("option", { name: "source" })).toBeNull(); expect(screen.queryByRole("option", { name: "retired" })).toBeNull();
  fireEvent.change(screen.getByLabelText("Surviving function"), { target: { value: "target" } }); await preview();
  fireEvent.change(screen.getByLabelText("Function action"), { target: { value: "retire" } }); expect(screen.queryByLabelText("Change preview")).toBeNull();
});
it("shows function usage and recommends merging before retiring", async () => {
  mocks.preview.mockResolvedValue({ ok: true, preview: { errors: [], usage_count: 7 } });
  render(<CleanupForm request={{ kind: "function", source: "source", target: "", operation: "retire" }} />); await preview(); expect(screen.getByText(/7 ingredients use this function/)).toHaveTextContent("Prefer merge");
});
it("requires confirmed brand edits and reports errors", async () => {
  const entry = { id: "b", name: "Brand", slug: "brand", retired: false, merged_into_id: null, usage: 2 };
  render(<BrandEditor entry={entry} entries={[entry]} />); expect(screen.getByRole("button", { name: "Save brand" })).toBeDisabled();
  fireEvent.change(screen.getByLabelText("Edit reason (at least 10 characters)"), { target: { value: "Correct brand spelling" } }); fireEvent.click(screen.getByLabelText("Confirm brand edit"));
  fireEvent.change(screen.getByLabelText("Brand name"), { target: { value: "Brand edited" } }); expect(screen.getByRole("button", { name: "Save brand" })).toBeDisabled();
  fireEvent.click(screen.getByLabelText("Confirm brand edit")); fireEvent.click(screen.getByRole("button", { name: "Save brand" }));
  await waitFor(() => expect(mocks.update).toHaveBeenCalledWith("b", "Brand edited", "brand", "Correct brand spelling", true)); expect(mocks.refresh).toHaveBeenCalled();
});
it("does not offer actions on a merged function or brand", () => {
  render(<><FunctionEditor entry={{ id: "f", slug: "source", retired: true, merged_into_slug: "target", usage: 0 }} entries={[]} /><BrandEditor entry={{ id: "b", name: "Source", slug: "source", retired: true, merged_into_id: "t", usage: 0 }} entries={[]} /></>);
  expect(screen.queryByRole("button")).toBeNull(); expect(screen.getByText(/Merged into target/)).toBeVisible();
});
