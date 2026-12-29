import { describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach } from "vitest";
import { BrandPicker } from "@/components/BrandPicker";
import { IngredientPicker } from "@/components/IngredientPicker";
import {
  auditTouches,
  auditUndoState,
  brandPayload,
  cachedCosingRef,
  cosingRefFromText,
  cosingRefFromUrl,
  ingredientCosingRef,
  failedSubmissions,
  processingSubmissions,
  formulaPayload,
  ingredientDisplayName,
  ingredientRows,
  instantAllowed,
  isCurator,
  applyTokenOrder,
  moveToken,
  reviewTokens,
  shiftToken,
  searchIngredients,
  submissionRows,
  syncCosingSource,
} from "./workspace";
import {
  blankProposalItem,
  describeProposalItem,
  missingDraftSections,
  orderDraftEntries,
  draftItemPayload,
  proposalKinds,
} from "./catalog";
import type { Audit, Ingredient, Snapshot } from "./types";

const ingredient = (
  id: string,
  name: string,
  created_at: string,
): Ingredient => ({
  id,
  inci_name: name,
  created_at,
  cosing_ref_no: null,
  cas_no: null,
  ec_no: null,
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
    ingredient_eu_annex_entries: [],
    ingredient_regulatory_flags: [],
    ingredient_interactions: [],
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
  fireEvent.focus(input);
  fireEvent.change(input, { target: { value: "Exist" } });
  expect(screen.getByText('+ Create "Exist"')).toBeTruthy();
  fireEvent.keyDown(input, { key: "Enter" });
  expect(onChange).toHaveBeenLastCalledWith({ name: "Exist" });
});
it("brand picker badges a chosen brand that is not in the catalog yet", () => {
  const brands = [{ id: "brand", name: "Existing", website: null }];
  const { rerender } = render(
    <BrandPicker
      brands={brands}
      value={{ name: "Fresh" }}
      onChange={vi.fn()}
    />,
  );
  expect(
    screen.getByText("New brand - will be created on approve"),
  ).toBeTruthy();
  rerender(
    <BrandPicker brands={brands} value={{ id: "brand" }} onChange={vi.fn()} />,
  );
  expect(screen.queryByText(/New brand/)).toBeNull();
  rerender(
    <BrandPicker
      brands={brands}
      value={{ name: "Fresh" }}
      onChange={vi.fn()}
      createdOn="save"
    />,
  );
  expect(screen.getByText("New brand - will be created on save")).toBeTruthy();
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
it("submissions split into ready review rows, history statuses, and failed pending jobs", () => {
  const data = fixture();
  data.submissions = ["ready", "pending", "pending", "approved", "pending"].map(
    (status, i) => ({
      id: String(i),
      status,
      brand_name: "Brand",
      product_name: "Product",
      created_at: `2026-01-0${5 - i}`,
      product_id: null,
      reject_reason: null,
    }),
  );
  data.submission_jobs = [
    { submission_id: "1", attempts: 1, last_error: "error", locked_at: null },
    { submission_id: "2", attempts: 3, last_error: null, locked_at: null },
    { submission_id: "3", attempts: 3, last_error: "error", locked_at: null },
    { submission_id: "4", attempts: 1, last_error: null, locked_at: null },
  ];
  expect(
    failedSubmissions(data).map(({ submission, job }) => [
      submission.id,
      job.attempts,
    ]),
  ).toEqual([
    ["1", 1],
    ["2", 3],
  ]);
  expect(submissionRows(data, "ready").map((s) => s.id)).toEqual(["0"]);
  expect(submissionRows(data, "pending").map((s) => s.id)).toEqual([
    "4",
    "2",
    "1",
  ]);
  expect(submissionRows(data, "approved").map((s) => s.id)).toEqual(["3"]);
});
it("review tokens use suggestions only for pending rows", () => {
  const token = (position: number, suggested: string | null) => ({
    id: `token-${position}`,
    submission_id: "s",
    position,
    raw_text: `Token ${position}`,
    ingredient_id: null,
    suggested_ingredient_id: suggested,
    resolution: "pending",
    evidence: null,
  });
  const tokens = [
    token(2, null),
    token(0, "a"),
    { ...token(1, null), submission_id: "other" },
  ];
  expect(
    reviewTokens(tokens, "s").map((t) => [
      t.position,
      t.resolution,
      t.ingredient_id,
    ]),
  ).toEqual([
    [0, "matched", "a"],
    [2, "pending", null],
  ]);
  expect(
    reviewTokens([{ ...tokens[1], resolution: "junk" }, tokens[0]], "s").map(
      (t) => [t.position, t.resolution, t.ingredient_id],
    ),
  ).toEqual([
    [0, "junk", null],
    [2, "pending", null],
  ]);
});
it("CosIng URLs fill the reference and numeric references fill the details URL", () => {
  const details = "https://ec.europa.eu/growth/tools-databases/cosing/details/";
  expect(cosingRefFromUrl(` ${details}79557 `)).toBe("79557");
  expect(cosingRefFromUrl(`${details}79557/?lang=en`)).toBe("79557");
  expect(
    cosingRefFromUrl("https://example.test/cosing/details/79557"),
  ).toBeNull();
  expect(
    syncCosingSource({ url: "", ref: "" }, { url: `${details}79557` }),
  ).toEqual({ url: `${details}79557`, ref: "79557" });
  expect(
    syncCosingSource(
      { url: "https://example.test", ref: "1" },
      { url: "https://other.test" },
    ),
  ).toEqual({ url: "https://other.test", ref: "1" });
  expect(syncCosingSource({ url: "", ref: "" }, { ref: "79557" })).toEqual({
    url: `${details}79557`,
    ref: "79557",
  });
  expect(
    syncCosingSource({ url: `${details}795`, ref: "795" }, { ref: "7955" }),
  ).toEqual({ url: `${details}7955`, ref: "7955" });
  expect(
    syncCosingSource(
      { url: "https://supplier.test/spec", ref: "" },
      { ref: "79557" },
    ),
  ).toEqual({ url: "https://supplier.test/spec", ref: "79557" });
  expect(syncCosingSource({ url: "", ref: "" }, { ref: "CI 77891" })).toEqual({
    url: "",
    ref: "CI 77891",
  });
});
it("CosIng references are read from reference text, cached lookups, and sources", () => {
  const details = "https://ec.europa.eu/growth/tools-databases/cosing/details/";
  expect(cosingRefFromText("CosIng: PEG-100 STEARATE · Reference 77453")).toBe(
    "77453",
  );
  expect(cosingRefFromText("reference 77453")).toBe("77453");
  expect(cosingRefFromText(`${details}77453`)).toBe("77453");
  expect(cosingRefFromText("Reference unavailable")).toBeNull();
  expect(cosingRefFromText("Reference 77453a")).toBeNull();
  expect(cosingRefFromText("Preferred Reference")).toBeNull();
  expect(cosingRefFromText("")).toBeNull();
  expect(cosingRefFromText(null)).toBeNull();
  const lookup = (
    id: string,
    name: string,
    result: unknown,
    created_at: string,
  ): Audit => ({
    id,
    entity_type: "cosing_lookup",
    entity_id: id,
    action: "checked",
    before: null,
    after: { name, result },
    actor: null,
    reason: null,
    created_at,
    payload: {},
  });
  const peg = {
    inci_name: "PEG-100 STEARATE",
    ref_no: "77453",
    url: `${details}77453`,
  };
  const audit = [lookup("l1", " peg-100 stearate ", peg, "2026-01-01")];
  expect(cachedCosingRef(audit, "PEG-100 STEARATE")).toBe("77453");
  expect(
    cachedCosingRef(
      [
        lookup(
          "l1",
          "PEG-100 STEARATE",
          { url: `${details}77453` },
          "2026-01-01",
        ),
      ],
      "PEG-100 STEARATE",
    ),
  ).toBe("77453");
  expect(
    cachedCosingRef(
      [
        lookup("l1", "PEG-100 STEARATE", peg, "2026-01-01"),
        lookup("l2", "PEG-100 STEARATE", null, "2026-02-01"),
      ],
      "PEG-100 STEARATE",
    ),
  ).toBeNull();
  expect(cachedCosingRef(audit, "Glycerin")).toBeNull();
  expect(
    cachedCosingRef(
      [
        lookup(
          "l1",
          "PEG-100 STEARATE",
          { ref_no: "unavailable" },
          "2026-01-01",
        ),
      ],
      "PEG-100 STEARATE",
    ),
  ).toBeNull();
  const data = fixture();
  const target = {
    ...ingredient("p", "PEG-100 STEARATE", "2026-01-01"),
  };
  data.audit_log = audit;
  expect(ingredientCosingRef(target, data)).toBe("77453");
  data.sources = [
    {
      id: "s1",
      url: "https://supplier.test/spec",
      title: "CosIng: PEG-100 STEARATE · Reference 11111",
    },
  ];
  data.ingredient_sources = [
    { ingredient_id: "p", source_id: "s1", supports: "existence" },
  ];
  expect(ingredientCosingRef(target, data)).toBe("11111");
  data.sources = [{ id: "s1", url: `${details}22222`, title: null }];
  expect(ingredientCosingRef(target, data)).toBe("22222");
  data.ingredient_sources = [
    { ingredient_id: "other", source_id: "s1", supports: "existence" },
  ];
  expect(ingredientCosingRef(target, data)).toBe("77453");
  expect(ingredientCosingRef({ ...target, cosing_ref_no: "33333" }, data)).toBe(
    "33333",
  );
  expect(
    ingredientCosingRef({ ...target, inci_name: "Glycerin" }, data),
  ).toBeNull();
});
it("audit undo classification mirrors undo_audit_log_entry", () => {
  const entry = (id: string, overrides: Partial<Audit>): Audit => ({
    id,
    entity_type: "ingredient_note",
    entity_id: "note",
    action: "upsert_note",
    before: null,
    after: { id: "note", ingredient_id: "b" },
    actor: null,
    reason: null,
    created_at: "2026-01-01",
    payload: {},
    ...overrides,
  });
  const undone = entry("undone", {});
  const undo = entry("undo", {
    action: "undo",
    payload: { reverted_audit_id: "undone" },
  });
  const log = [
    entry("note", {}),
    undone,
    undo,
    entry("approve", { entity_type: "submission", action: "approve" }),
    entry("publish", { entity_type: "ingredient", action: "publish_draft" }),
    entry("merge", { entity_type: "ingredient", action: "merge" }),
    entry("lookup", { entity_type: "cosing_lookup", action: "create" }),
    entry("empty", { entity_type: "brand", action: "update", after: null }),
    entry("formula", {
      entity_type: "product_formula",
      action: "edit_formula",
    }),
  ];
  expect(
    Object.fromEntries(log.map((a) => [a.id, auditUndoState(a, log)])),
  ).toEqual({
    note: "reversible",
    undone: "undone",
    undo: null,
    approve: "not_reversible",
    publish: "not_reversible",
    merge: "not_reversible",
    lookup: "not_reversible",
    empty: "not_reversible",
    formula: "reversible",
  });
  expect(auditTouches(log[0], "b", [])).toBe(true);
  expect(
    auditTouches(
      entry("pair", {
        entity_type: "ingredient_interaction",
        entity_id: "pair",
        after: { ingredient_a_id: "a", ingredient_b_id: "b" },
      }),
      "b",
      [],
    ),
  ).toBe(true);
  expect(auditTouches(log[3], "b", [])).toBe(false);
});
it("draft items validate and emit exactly the keys publish_ingredient_draft reads", () => {
  const data = fixture();
  data.functions = [
    { id: "f", code: "humectant", label: "Humectant", description: null },
  ];
  const payload = (item: Record<string, string | number | undefined>) =>
    draftItemPayload({ kind: "alias", ...item }, data, "a");
  expect(payload({ alias: " Vitamin ", source_url: " " })).toEqual({
    kind: "alias",
    alias: "Vitamin",
  });
  expect(
    payload({
      kind: "warning",
      warning_kind: "irritation",
      scope: "",
      severity: "caution",
      message: "Can irritate at high strength",
      source_url: "https://example.test/a",
    }),
  ).toEqual({
    kind: "warning",
    warning_kind: "irritation",
    severity: "caution",
    message: "Can irritate at high strength",
    source_url: "https://example.test/a",
  });
  expect(
    payload({ kind: "function", code: "humectant", label: "stale" }),
  ).toEqual({
    kind: "function",
    code: "humectant",
    label: "Humectant",
  });
  expect(
    payload({
      kind: "note",
      note_kind: "quick_fact",
      body: "Fact",
      sort_order: "2",
    }),
  ).toEqual({
    kind: "note",
    note_kind: "quick_fact",
    body: "Fact",
    sort_order: 2,
  });
  expect(
    payload({
      kind: "interaction",
      other_ingredient_id: "b",
      interaction_kind: "works_well",
      message: "Pairs",
    }),
  ).toEqual({
    kind: "interaction",
    other_ingredient_id: "b",
    interaction_kind: "works_well",
    message: "Pairs",
  });
  for (const item of [
    { kind: "summary", summary: "Retired" },
    { kind: "identity", cas_no: " " },
    { alias: "" },
    { alias: "x", source_url: "javascript:alert(1)" },
    { kind: "tag", type: "texture", label: "Silky" },
    { kind: "function", code: "invented" },
    { kind: "note", note_kind: "usage_tip", body: "x", sort_order: "1.5" },
    {
      kind: "regulation",
      authority: "EU",
      status: "allowed",
      checked_at: "2026-02-30",
    },
    {
      kind: "interaction",
      other_ingredient_id: "c",
      interaction_kind: "avoid",
      message: "Unverified",
    },
    {
      kind: "interaction",
      other_ingredient_id: "a",
      interaction_kind: "avoid",
      message: "Self",
    },
  ])
    expect(typeof payload(item)).toBe("string");
  for (const kind of proposalKinds)
    expect(blankProposalItem(kind).kind).toBe(kind);
  expect(blankProposalItem("warning")).toMatchObject({
    warning_kind: "time_of_day",
    scope: "",
    severity: "info",
  });
  expect(
    describeProposalItem(
      {
        kind: "interaction",
        other_ingredient_id: "b",
        interaction_kind: "avoid",
      },
      data,
    ),
  ).toBe("Ingredient pairing · avoid · Aqua");
  expect(describeProposalItem({ kind: "tip" }, data)).toBe("tip");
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

it("pending jobs without an error are processing, queued until locked and running while locked", () => {
  const data = fixture();
  data.submissions = ["pending", "pending", "pending", "pending", "ready"].map(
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
    { submission_id: "0", attempts: 0, last_error: null, locked_at: null },
    {
      submission_id: "1",
      attempts: 1,
      last_error: null,
      locked_at: "2026-01-01T00:00:00Z",
    },
    { submission_id: "2", attempts: 1, last_error: "error", locked_at: null },
    { submission_id: "3", attempts: 3, last_error: null, locked_at: null },
  ];
  expect(
    processingSubmissions(data).map(({ submission, status, job }) => [
      submission.id,
      status,
      job.attempts,
    ]),
  ).toEqual([
    ["0", "queued", 0],
    ["1", "running", 1],
  ]);
});
it("draft overview puts profile and quick facts ahead of other proposal items", () => {
  const entries = [
    { key: 0, item: { kind: "function", code: "humectant" } },
    { key: 1, item: { kind: "note", note_kind: "usage_tip", body: "Tip" } },
    { key: 2, item: { kind: "note", note_kind: "quick_fact", body: "Fact" } },
    { key: 3, item: { kind: "profile", rating: "goodie", summary: "Summary" } },
    { key: 4, item: { kind: "alias", alias: "Alias" } },
  ];
  expect(orderDraftEntries(entries).map((entry) => entry.key)).toEqual([
    3, 2, 0, 1, 4,
  ]);
});

it("missing draft sections lists the catalog sections an ingredient has no records for", () => {
  const data = fixture();
  const id = "ingredient";
  data.ingredient_profiles = [
    {
      ingredient_id: id,
      rating: "goodie",
      summary: "Summary",
      source_id: null,
    },
  ];
  data.ingredient_notes = [
    {
      id: "note",
      ingredient_id: id,
      kind: "quick_fact",
      body: "Fact",
      sort_order: 0,
      source_id: null,
    },
  ];
  data.ingredient_interactions = [
    {
      id: "pair",
      ingredient_a_id: "other",
      ingredient_b_id: id,
      kind: "works_well",
      message: "Pairs well",
      source_id: null,
    },
  ];
  expect(missingDraftSections(id, data)).toEqual([
    "notes",
    "functions",
    "tags",
    "warnings",
    "regulations",
  ]);
  expect(missingDraftSections("empty", data)).toEqual([
    "summary",
    "quick_facts",
    "notes",
    "functions",
    "tags",
    "warnings",
    "regulations",
    "pairings",
  ]);
});

it("top-level product, ingredient, and brand deletes are not auto-reversible", () => {
  const base = {
    id: "audit",
    entity_id: "record",
    action: "delete",
    before: { id: "record" },
    after: null,
    actor: null,
    reason: "cleanup",
    created_at: "2026-01-01",
    payload: {},
  };
  for (const entity_type of ["product", "ingredient", "brand"])
    expect(auditUndoState({ ...base, entity_type }, [])).toBe("not_reversible");
  expect(
    auditUndoState({ ...base, entity_type: "ingredient_interaction" }, []),
  ).toBe("reversible");
});

it("formats ingredient names without changing stored names", () => {
  expect(ingredientDisplayName("  TITANIUM   DIOXIDE ")).toBe(
    "Titanium Dioxide",
  );
  expect(ingredientDisplayName("CI 77891")).toBe("CI 77891");
  expect(ingredientDisplayName("PEG-40 HYDROGENATED CASTOR OIL")).toBe(
    "PEG-40 Hydrogenated Castor Oil",
  );
});

it("ranks exact names, aliases, prefixes and unordered words and excludes merged ingredients", () => {
  const rows = [
    ingredient("ti", "TITANIUM DIOXIDE", ""),
    ingredient("ni", "NIACINAMIDE", ""),
    ingredient("exact", "Vitamin B3", ""),
    ingredient("prefix", "Vitamin B3 Complex", ""),
    { ...ingredient("merged", "Vitamin B3", ""), merged_into_id: "exact" },
  ];
  const aliases = [{ id: "alias", ingredient_id: "ni", alias: "Vitamin B3" }];
  expect(
    searchIngredients(rows, aliases, "dioxide titanium").map((i) => i.id),
  ).toEqual(["ti"]);
  expect(
    searchIngredients(rows, aliases, "vitamin b3").map((i) => i.id),
  ).toEqual(["exact", "ni", "prefix"]);
  expect(
    searchIngredients(rows, aliases, "b3 vitamin").map((i) => i.id),
  ).toEqual(["exact", "prefix", "ni"]);
  expect(
    searchIngredients(rows, aliases, "niacinamide b3").map((i) => i.id),
  ).toEqual(["ni"]);
  expect(rows[0].inci_name).toBe("TITANIUM DIOXIDE");
});
it("moves a dragged token to the drop target and shifts tokens one step", () => {
  const ids = ["a", "b", "c", "d"];
  expect(moveToken(ids, "d", "b")).toEqual(["a", "d", "b", "c"]);
  expect(moveToken(ids, "a", "c")).toEqual(["b", "c", "a", "d"]);
  expect(moveToken(ids, "b", "b")).toBe(ids);
  expect(moveToken(ids, "x", "b")).toBe(ids);
  expect(shiftToken(ids, "c", -1)).toEqual(["a", "c", "b", "d"]);
  expect(shiftToken(ids, "c", 1)).toEqual(["a", "b", "d", "c"]);
  expect(shiftToken(ids, "a", -1)).toBe(ids);
  expect(shiftToken(ids, "d", 1)).toBe(ids);
});
it("applies a saved token order only while it still matches the token set", () => {
  const tokens = [{ id: "a" }, { id: "b" }, { id: "c" }];
  expect(applyTokenOrder(tokens, ["c", "a", "b"]).map((t) => t.id)).toEqual([
    "c",
    "a",
    "b",
  ]);
  expect(applyTokenOrder(tokens, null)).toBe(tokens);
  expect(applyTokenOrder(tokens, ["c", "a"])).toBe(tokens);
  expect(applyTokenOrder(tokens, ["c", "a", "z"])).toBe(tokens);
  expect(applyTokenOrder([...tokens, { id: "d" }], ["c", "a", "b"])).toEqual([
    ...tokens,
    { id: "d" },
  ]);
});
