import {
  cleanup,
  fireEvent,
  render,
  screen,
  waitFor,
} from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { VerifyWorkspace } from "./workspace";
import { renameIngredient } from "@/app/actions";
import type { Snapshot } from "@/lib/shared/types";

vi.mock("@/app/actions", () => ({
  renameIngredient: vi.fn(async () => ({ message: "Renamed" })),
  autoVerifyCosing: vi.fn(),
  callRpc: vi.fn(async () => ({ data: null })),
  runDrafts: vi.fn(),
}));

afterEach(() => {
  cleanup();
  vi.mocked(renameIngredient).mockClear();
});

function ingredient(id: string, inci_name: string) {
  return {
    id,
    inci_name,
    cosing_ref_no: null,
    cas_no: null,
    ec_no: null,
    verified_at: null,
    verified_by: null,
    merged_into_id: null,
    created_at: "2026-01-01",
  };
}

function snapshot(): Snapshot {
  return {
    brands: [],
    products: [],
    ingredients: [
      ingredient("niacinamide", "niacinamide"),
      ingredient("retinol", "Retinol"),
    ],
    ingredient_aliases: [],
    ingredient_profiles: [],
    product_formulas: [],
    product_ingredients: [],
    submissions: [],
    submission_jobs: [],
    submission_tokens: [],
    audit_log: [],
    ingredient_drafts: [],
    tags: [],
    functions: [],
    sources: [],
    ingredient_notes: [],
    ingredient_warnings: [],
    ingredient_regulations: [],
    ingredient_interactions: [],
    ingredient_sources: [],
    ingredient_functions: [],
    ingredient_tags: [],
    submission_photos: [],
    product_images: [],
  };
}

const nameInput = () => screen.getByLabelText("INCI name") as HTMLInputElement;
const aliasToggle = () =>
  screen.getByLabelText("Save current name as alias") as HTMLInputElement;
const saveButton = () => screen.getByRole("button", { name: "Save name" });

it("renames and saves the current name as an alias by default", async () => {
  render(<VerifyWorkspace data={snapshot()} id="niacinamide" />);
  expect(nameInput().value).toBe("niacinamide");
  expect(aliasToggle().checked).toBe(true);
  expect((saveButton() as HTMLButtonElement).disabled).toBe(true);
  fireEvent.change(nameInput(), { target: { value: "  Nicotinamide  " } });
  fireEvent.submit(nameInput().closest("form")!);
  await waitFor(() =>
    expect(renameIngredient).toHaveBeenCalledWith(
      "niacinamide",
      "Nicotinamide",
      true,
    ),
  );
});

it("renames without an alias when the checkbox is unchecked", async () => {
  render(<VerifyWorkspace data={snapshot()} id="niacinamide" />);
  fireEvent.click(aliasToggle());
  fireEvent.change(nameInput(), { target: { value: "Niacinamide" } });
  fireEvent.click(saveButton());
  await waitFor(() =>
    expect(renameIngredient).toHaveBeenCalledWith(
      "niacinamide",
      "Niacinamide",
      false,
    ),
  );
});

it("disables saving an empty name and resets when the ingredient changes", () => {
  const view = render(<VerifyWorkspace data={snapshot()} id="niacinamide" />);
  fireEvent.change(nameInput(), { target: { value: "   " } });
  expect((saveButton() as HTMLButtonElement).disabled).toBe(true);
  fireEvent.change(nameInput(), { target: { value: "Something" } });
  fireEvent.click(aliasToggle());
  view.rerender(<VerifyWorkspace data={snapshot()} id="retinol" />);
  expect(nameInput().value).toBe("Retinol");
  expect(aliasToggle().checked).toBe(true);
});

it("shows the update error", async () => {
  vi.mocked(renameIngredient).mockResolvedValueOnce({
    error: 'Ingredient "Retinol" already exists',
  });
  render(<VerifyWorkspace data={snapshot()} id="niacinamide" />);
  fireEvent.change(nameInput(), { target: { value: "Retinol" } });
  fireEvent.click(saveButton());
  expect((await screen.findByRole("alert")).textContent).toBe(
    'Ingredient "Retinol" already exists',
  );
});

it("keeps the ingredient detail visible after verification refreshes the record", () => {
  const data = snapshot();
  const view = render(<VerifyWorkspace data={data} id="niacinamide" />);
  view.rerender(
    <VerifyWorkspace
      data={{
        ...data,
        ingredients: data.ingredients.map((row) => ({
          ...row,
          verified_at: "2026-01-02",
        })),
      }}
      id="niacinamide"
    />,
  );
  expect(screen.getByText("Verified ingredient")).toBeTruthy();
  expect(nameInput().value).toBe("niacinamide");
});
