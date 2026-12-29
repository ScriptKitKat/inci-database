import {
  cleanup,
  fireEvent,
  render,
  screen,
  waitFor,
} from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { VerifyWorkspace } from "./workspace";
import { autoVerifyCosing, callRpc, renameIngredient } from "@/app/actions";
import { VerifyIngredient } from "@/components/IngredientDrawer";
import type { Snapshot } from "@/lib/shared/types";

vi.mock("@/app/actions", () => ({
  renameIngredient: vi.fn(async () => ({ message: "Renamed" })),
  autoVerifyCosing: vi.fn(async () => ({ message: "Verified" })),
  callRpc: vi.fn(async () => ({ data: null })),
  runDrafts: vi.fn(),
}));

afterEach(() => {
  cleanup();
  vi.mocked(renameIngredient).mockClear();
  vi.mocked(autoVerifyCosing).mockClear();
  vi.mocked(callRpc).mockClear();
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
    ingredient_eu_annex_entries: [],
    ingredient_regulatory_flags: [],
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

it.each(["Verify", "Verify + Run AI Draft →"])(
  "submits %s with empty source fields through the CosIng name lookup",
  async (buttonName) => {
    const data = snapshot();
    render(
      <VerifyIngredient
        ingredient={data.ingredients[0]}
        data={data}
        onDraft={vi.fn()}
      />,
    );
    expect(screen.getByLabelText("CosIng reference")).toHaveProperty("value", "");
    expect(screen.getByLabelText("Existence source URL")).toHaveProperty(
      "value",
      "",
    );
    expect(screen.getByLabelText("Existence source URL")).toHaveProperty(
      "required",
      false,
    );
    const button = screen.getByRole("button", { name: buttonName });
    expect(button).toHaveProperty("disabled", false);
    fireEvent.click(button);
    await waitFor(() =>
      expect(autoVerifyCosing).toHaveBeenCalledWith("niacinamide", undefined),
    );
    expect(callRpc).not.toHaveBeenCalled();
  },
);

it.each([
  { field: "CosIng reference", value: "55223" },
  {
    field: "Existence source URL",
    value: "https://ec.europa.eu/growth/tools-databases/cosing/details/55223",
  },
])("verifies through CosIng when $field is entered", async ({ field, value }) => {
  const data = snapshot();
  render(<VerifyIngredient ingredient={data.ingredients[0]} data={data} />);
  fireEvent.change(screen.getByLabelText(field), { target: { value } });
  fireEvent.click(screen.getByRole("button", { name: "Verify" }));
  await waitFor(() =>
    expect(autoVerifyCosing).toHaveBeenCalledWith("niacinamide", "55223"),
  );
  expect(callRpc).not.toHaveBeenCalled();
});

it("keeps manual verification for a non-CosIng existence source", async () => {
  const data = snapshot();
  render(<VerifyIngredient ingredient={data.ingredients[0]} data={data} />);
  fireEvent.change(screen.getByLabelText("Existence source URL"), {
    target: { value: "https://example.test/ingredient" },
  });
  fireEvent.click(screen.getByRole("button", { name: "Verify" }));
  await waitFor(() =>
    expect(callRpc).toHaveBeenCalledWith("verify_ingredient", {
      p_id: "niacinamide",
      p_source_url: "https://example.test/ingredient",
      p_cosing_ref_no: null,
    }),
  );
  expect(autoVerifyCosing).not.toHaveBeenCalled();
});
