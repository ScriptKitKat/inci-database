import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { IngredientsList } from "@/app/(workspace)/ingredients/list";
import type { SectionData } from "@/lib/shared/section-data";
import { IngredientRegulations } from "./IngredientRegulations";
import type { EuAnnexEntry, RegulatoryFlag } from "@/lib/shared/types";

vi.mock("@/app/actions", () => ({ callRpc: vi.fn() }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: vi.fn() }) }));

afterEach(cleanup);

it("renders regulatory badges, thresholds and annex conditions for the selected ingredient", () => {
  const flags: RegulatoryFlag[] = [
    { ingredient_id: "selected", source: "eu_fragrance_allergen", reference_key: "84", label: "Linalool", details: { leave_on_threshold_percent: 0.001, rinse_off_threshold_percent: 0.01 } },
    { ingredient_id: "selected", source: "echa_skin_sensitizer", reference_key: "603-235-00-2", label: "Linalool", details: { classification: "Skin Sens. 1B", hazard_statement: "H317" } },
    { ingredient_id: "selected", source: "fda_cosmetic", reference_key: "21 CFR 250.250", label: "Hexachlorophene", details: { status: "restricted", summary: "Prescription use only" } },
    { ingredient_id: "other", source: "fda_cosmetic", reference_key: "hidden", label: "Hidden", details: { status: "prohibited", summary: "Other ingredient" } },
  ];
  const entries: EuAnnexEntry[] = [
    { ingredient_id: "selected", annex: "V", reference_no: "57", status: "allowed", max_concentration: "0,0015 %", product_types: "Rinse-off", conditions: "Avoid contact with eyes" },
    { ingredient_id: "other", annex: "II", reference_no: "371", status: "prohibited", max_concentration: null, product_types: null, conditions: "Hidden condition" },
  ];
  render(<IngredientRegulations ingredientId="selected" data={{ ingredient_regulatory_flags: flags, ingredient_eu_annex_entries: entries }} />);
  expect(screen.getByRole("region", { name: "Regulations & allergens" })).toBeTruthy();
  expect(screen.getByText("EU fragrance allergen · Annex III/84")).toBeTruthy();
  expect(screen.getByText("Linalool · Label above 0.001% leave-on / 0.01% rinse-off.")).toBeTruthy();
  expect(screen.getByText(/ECHA skin sensitizer · Skin Sens. 1B · H317/)).toBeTruthy();
  expect(screen.getByText(/Index 603-235-00-2/)).toBeTruthy();
  expect(screen.getByText("FDA restricted · 21 CFR 250.250")).toBeTruthy();
  expect(screen.getByText("Prescription use only")).toBeTruthy();
  expect(screen.getByText("EU Annex V/57 · allowed")).toBeTruthy();
  expect(screen.getByText("Maximum concentration: 0,0015 %")).toBeTruthy();
  expect(screen.getByText("Rinse-off")).toBeTruthy();
  expect(screen.getByText("Avoid contact with eyes")).toBeTruthy();
  expect(screen.queryByText("Other ingredient")).toBeNull();
  expect(screen.queryByText("Hidden condition")).toBeNull();
});

it("shows an empty recorded-data state", () => {
  render(<IngredientRegulations ingredientId="selected" data={{ ingredient_regulatory_flags: [], ingredient_eu_annex_entries: [] }} />);
  expect(screen.getByText("No regulatory or allergen entries recorded.")).toBeTruthy();
});

it("marks ingredients with flags or annex entries in the library", () => {
  const data: SectionData<"ingredients"> = {
    ingredients: ["a", "b", "c"].map((id) => ({ id, inci_name: id === "c" ? "Glycerin" : id, cosing_ref_no: null, cas_no: null, ec_no: null, verified_at: null, verified_by: null, merged_into_id: null, created_at: "2026-01-01" })),
    ingredient_aliases: [],
    ingredient_profiles: [],
    ingredient_drafts: [],
    ingredient_regulatory_flags: [{ ingredient_id: "a", source: "fda_cosmetic", reference_key: "21 CFR 700.11", label: "Bithionol", details: { status: "prohibited", summary: "Prohibited" } }],
    ingredient_eu_annex_entries: [{ ingredient_id: "b", annex: "IV", reference_no: "1", status: "allowed", max_concentration: null, product_types: null, conditions: null }],
  };
  render(<IngredientsList data={data} />);
  expect(screen.getAllByText("Regulations / allergens")).toHaveLength(2);
  const glycerin = screen.getByRole("link", { name: "Glycerin" }).closest("tr");
  expect(glycerin?.textContent).not.toContain("Regulations / allergens");
});
