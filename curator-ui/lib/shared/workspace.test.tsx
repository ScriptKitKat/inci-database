import { describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach } from "vitest";
import { BrandPicker } from "@/components/BrandPicker";
import { IngredientPicker } from "@/components/IngredientPicker";
import {
  brandPayload,
  formulaPayload,
  ingredientRows,
  instantAllowed,
  isCurator,
  searchIngredients,
  submissionRows,
} from "./workspace";
import type { Ingredient, Snapshot } from "./types";

const ingredient = (
  id: string,
  name: string,
  created_at: string,
): Ingredient => ({
  id,
  inci_name: name,
  created_at,
  cosing_ref_no: null,
  verified_at: null,
  verified_by: null,
  merged_into_id: null,
});
function fixture(): Snapshot {
  const data: Snapshot = {
    brands: [],
    products: [],
    ingredients: [],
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
    ingredient_sources: [],
    ingredient_functions: [],
    ingredient_tags: [],
    submission_photos: [],
    product_images: [],
  };
  data.ingredients = [
    ingredient("a", "Zinc", "2026-01-01"),
    { ...ingredient("b", "Aqua", "2026-02-01"), verified_at: "2026-02-01" },
    ingredient("c", "Glycerin", "2026-03-01"),
  ];
  data.ingredient_aliases = [
    { id: "alias", ingredient_id: "b", alias: "Water" },
  ];
  data.ingredient_profiles = [
    {
      ingredient_id: "a",
      rating: "goodie",
      summary: "Summary",
      source_id: "source",
    },
  ];
  return data;
}
afterEach(cleanup);
describe("curator gate", () => {
  it("requires a signed-in user and boolean curator app metadata", () => {
    for (const user of [
      null,
      undefined,
      {},
      { app_metadata: { glowly_curator: "true" } },
      { app_metadata: { glowly_curator: false } },
    ])
      expect(isCurator(user)).toBe(false);
    expect(isCurator({ app_metadata: { glowly_curator: true } })).toBe(true);
  });
});
it("brand picker selects an explicit inline create and reuses case-insensitive matches", () => {
  const onChange = vi.fn();
  render(
    <BrandPicker
      brands={[{ id: "brand", name: "Existing", website: null }]}
      value={null}
      onChange={onChange}
    />,
  );
  const input = screen.getByRole("combobox");
  fireEvent.focus(input);
  fireEvent.change(input, { target: { value: "  New brand  " } });
  fireEvent.click(screen.getByText('+ Create "New brand"'));
  expect(onChange).toHaveBeenCalledWith({ name: "New brand" });
  fireEvent.focus(input);
  fireEvent.change(input, { target: { value: "existing" } });
  expect(screen.queryByText(/\+ Create/)).toBeNull();
  fireEvent.click(screen.getByRole("option", { name: "Existing" }));
  expect(onChange).toHaveBeenLastCalledWith({ id: "brand" });
});
it("ingredient picker live-filters INCI names and aliases, excludes source and merged records", () => {
  const data = fixture();
  expect(
    searchIngredients(data.ingredients, data.ingredient_aliases, "water").map(
      (i) => i.id,
    ),
  ).toEqual(["b"]);
  expect(
    searchIngredients(data.ingredients, data.ingredient_aliases, "GLYC").map(
      (i) => i.id,
    ),
  ).toEqual(["c"]);
  expect(
    searchIngredients(data.ingredients, data.ingredient_aliases, "water", "b"),
  ).toEqual([]);
  const changed = vi.fn();
  render(<IngredientPicker data={data} value={null} onChange={changed} />);
  fireEvent.focus(screen.getByRole("combobox"));
  fireEvent.change(screen.getByRole("combobox"), {
    target: { value: "water" },
  });
  fireEvent.click(screen.getByRole("option", { name: /Aqua/ }));
  expect(changed).toHaveBeenCalledWith("b");
});
it("submission tabs restrict failed jobs to pending errors or exhausted retries", () => {
  const data = fixture();
  data.submissions = ["ready", "pending", "pending", "approved"].map(
    (status, i) => ({
      id: String(i),
      status,
      brand_name: "Brand",
      product_name: "Product",
      created_at: "2026-01-01",
      product_id: null,
      reject_reason: null,
    }),
  );
  data.submission_jobs = [
    { submission_id: "1", attempts: 1, last_error: "error" },
    { submission_id: "2", attempts: 3, last_error: null },
    { submission_id: "3", attempts: 3, last_error: "error" },
  ];
  expect(submissionRows(data, "failed").map((s) => s.id)).toEqual(["1", "2"]);
  expect(submissionRows(data, "ready").map((s) => s.id)).toEqual(["0"]);
});
it("sorts unrated first, alphabetically, and by creation time; applies verification and draft filters", () => {
  const data = fixture();
  const ids = (sort: string, filter = "all") =>
    ingredientRows(data, "", filter, sort).map((i) => i.id);
  expect(ids("unrated")).toEqual(["b", "c", "a"]);
  expect(ids("alphabetical")).toEqual(["b", "c", "a"]);
  expect(ids("newest")).toEqual(["c", "b", "a"]);
  expect(ids("oldest")).toEqual(["a", "b", "c"]);
  expect(ids("unrated", "verified")).toEqual(["b"]);
  expect(ids("unrated", "unverified")).toEqual(["c", "a"]);
  data.ingredient_drafts = [
    {
      id: "d",
      ingredient_id: "b",
      status: "pending",
      proposal: [],
      created_at: "2026-01-01",
    },
  ];
  expect(ids("unrated", "pending")).toEqual(["b"]);
  data.ingredients[0].merged_into_id = "b";
  expect(ids("unrated", "merged")).toEqual(["a"]);
});
it("instant draft selection accepts only one through five", () => {
  for (const count of [0, 6, 50])
    expect(instantAllowed(Array(count).fill("id"))).toBe(false);
  for (const count of [1, 5])
    expect(instantAllowed(Array(count).fill("id"))).toBe(true);
});
it("maps brand choices and formula edits to mutually exclusive RPC payloads", () => {
  expect(brandPayload({ name: " New " })).toEqual({
    p_brand_id: null,
    p_brand_name: "New",
  });
  expect(brandPayload({ id: "existing" })).toEqual({
    p_brand_id: "existing",
    p_brand_name: null,
  });
  expect(
    formulaPayload([
      { raw_text: " Water ", ingredient_id: null, is_optional: true },
    ]),
  ).toEqual([
    { position: 0, raw_text: "Water", ingredient_id: null, is_optional: true },
  ]);
});
