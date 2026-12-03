import "@testing-library/jest-dom/vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { BulkActionPanel, BulkCheckbox, BulkSelectAll, BulkSelection } from "./BulkSelection";

const mocks = vi.hoisted(() => ({ preview: vi.fn(), apply: vi.fn(), refresh: vi.fn() }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: mocks.refresh }) }));
vi.mock("@/app/bulk-actions", () => ({ previewBulkAction: mocks.preview, applyBulkAction: mocks.apply }));
afterEach(cleanup);
const items = [{ id: "i1", label: "Wax" }, { id: "i2", label: "Oil" }, { id: "i3", label: "Water" }];
const preview = { items: [{ id: "i1", label: "Wax", ok: true, error: null, affected: 3 }, { id: "i2", label: "Oil", ok: false, error: "Already retired.", affected: null }], expected: { i1: "h1", i2: "h2" } };
beforeEach(() => {
  vi.resetAllMocks(); mocks.preview.mockResolvedValue({ ok: true, preview });
  mocks.apply.mockResolvedValue({ ok: true, items: [{ id: "i1", label: "Wax", ok: true, error: null, affected: 3 }, { id: "i2", label: "Oil", ok: false, error: "Changed since the preview. Preview again.", affected: null }] });
});
function renderList(entity: "ingredient" | "brand" = "ingredient") {
  render(<BulkSelection items={items}><BulkActionPanel entity={entity} targets={[{ id: "b9", label: "Survivor brand" }]} /><BulkSelectAll label="Select all on this page" />
    {items.map((item) => <BulkCheckbox key={item.id} id={item.id} label={item.label} />)}</BulkSelection>);
}
const reason = () => screen.getByLabelText("Reason (at least 10 characters)");

it("selects rows individually and all at once", () => {
  renderList();
  fireEvent.click(screen.getByLabelText("Select Wax")); expect(screen.getByText("1 selected")).toBeInTheDocument();
  fireEvent.click(screen.getByLabelText("Select all on this page")); expect(screen.getByText("3 selected")).toBeInTheDocument();
  for (const item of items) expect(screen.getByLabelText(`Select ${item.label}`)).toBeChecked();
  fireEvent.click(screen.getByLabelText("Select all on this page")); expect(screen.getByText("0 selected · select rows to apply a bulk action.")).toBeInTheDocument();
  expect(screen.queryByRole("button", { name: "Preview bulk change" })).toBeNull();
});
it("previews counts and per-item failures, then applies one reason and reports partial failure", async () => {
  renderList();
  fireEvent.click(screen.getByLabelText("Select Wax")); fireEvent.click(screen.getByLabelText("Select Oil"));
  const previewButton = screen.getByRole("button", { name: "Preview bulk change" }); expect(previewButton).toBeDisabled();
  fireEvent.change(reason(), { target: { value: "Not real ingredients" } }); expect(previewButton).toBeEnabled();
  fireEvent.click(previewButton);
  const section = await screen.findByLabelText("Bulk preview");
  expect(section).toHaveTextContent("Retire: 1 of 2 will change, 1 will fail.");
  expect(section).toHaveTextContent("Wax · used in 3 products"); expect(section).toHaveTextContent("Oil: Already retired.");
  expect(mocks.preview).toHaveBeenCalledWith({ entity: "ingredient", operation: "retire", ids: ["i1", "i2"], target: null }, "Not real ingredients");
  const apply = within(section).getByRole("button", { name: "Apply bulk change" }); expect(apply).toBeDisabled();
  fireEvent.click(screen.getByLabelText("Apply to 1 item")); fireEvent.click(apply);
  const result = await screen.findByLabelText("Bulk result");
  expect(result).toHaveTextContent("1 changed, 1 failed."); expect(result).toHaveTextContent("Oil: Changed since the preview. Preview again.");
  expect(mocks.apply).toHaveBeenCalledWith({ entity: "ingredient", operation: "retire", ids: ["i1", "i2"], target: null }, "Not real ingredients", true, { i1: "h1", i2: "h2" });
  expect(mocks.refresh).toHaveBeenCalled();
  expect(screen.getByLabelText("Select Wax")).not.toBeChecked(); expect(screen.getByLabelText("Select Oil")).toBeChecked();
});
it("hides a stale preview when the selection, action or reason changes", async () => {
  renderList();
  fireEvent.click(screen.getByLabelText("Select Wax")); fireEvent.change(reason(), { target: { value: "Not real ingredients" } });
  fireEvent.click(screen.getByRole("button", { name: "Preview bulk change" })); await screen.findByLabelText("Bulk preview");
  fireEvent.click(screen.getByLabelText("Select Water")); expect(screen.queryByLabelText("Bulk preview")).toBeNull();
  fireEvent.click(screen.getByLabelText("Select Water")); expect(screen.getByLabelText("Bulk preview")).toBeInTheDocument();
  fireEvent.change(screen.getByLabelText("Action"), { target: { value: "restore" } }); expect(screen.queryByLabelText("Bulk preview")).toBeNull();
});
it("requires a survivor for merges and sends it", async () => {
  mocks.preview.mockResolvedValue({ ok: true, preview: { items: [{ id: "i1", label: "Wax", ok: true, error: null, affected: 2 }], expected: { i1: "h1" } } });
  renderList("brand");
  fireEvent.click(screen.getByLabelText("Select Wax")); fireEvent.change(reason(), { target: { value: "Duplicate brand names" } });
  const previewButton = screen.getByRole("button", { name: "Preview bulk change" }); expect(previewButton).toBeDisabled();
  fireEvent.change(screen.getByLabelText("Survivor"), { target: { value: "b9" } }); fireEvent.click(previewButton);
  expect(await screen.findByLabelText("Bulk preview")).toHaveTextContent("Wax · moves 2 products");
  expect(mocks.preview).toHaveBeenCalledWith({ entity: "brand", operation: "merge", ids: ["i1"], target: "b9" }, "Duplicate brand names");
});
it("shows preview errors from the server", async () => {
  mocks.preview.mockResolvedValue({ ok: false, error: "unsupported bulk action" });
  renderList(); fireEvent.click(screen.getByLabelText("Select Wax")); fireEvent.change(reason(), { target: { value: "Not real ingredients" } });
  fireEvent.click(screen.getByRole("button", { name: "Preview bulk change" }));
  expect(await screen.findByRole("alert")).toHaveTextContent("unsupported bulk action");
  await waitFor(() => expect(screen.queryByLabelText("Bulk preview")).toBeNull());
});
