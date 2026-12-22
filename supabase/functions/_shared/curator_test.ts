import {
  batchInput,
  curatorHandler,
  draftSections,
  ingredientIds,
  RequestError,
} from "./curator.ts";
import { validateProposal } from "./proposal.ts";

function assert(value: unknown) {
  if (!value) throw new Error("Assertion failed");
}
function rejects(action: () => unknown) {
  try {
    action();
  } catch {
    return;
  }
  throw new Error("Expected rejection");
}

Deno.test("curator handlers reject anonymous and ordinary users before action", async () => {
  const handler = curatorHandler(
    () => Promise.reject(new Error("Action must not run")),
    () => Promise.reject(new RequestError(403, "Curator access required")),
  );
  assert(
    (await handler(new Request("http://localhost", { method: "POST" })))
      .status === 401,
  );
  assert(
    (await handler(
      new Request("http://localhost", {
        method: "POST",
        headers: { Authorization: "Bearer ordinary" },
      }),
    )).status === 403,
  );
});
Deno.test("instant selection and batch limits are validated", () => {
  const id = "10000000-0000-0000-0000-000000000001";
  assert(ingredientIds([id], 5)[0] === id);
  for (const value of [[], ["bad"], Array(6).fill(id)]) {
    rejects(() => ingredientIds(value, 5));
  }
  for (const draft_limit of [0, 101, 1.5, "5"]) {
    rejects(() => batchInput({ draft_limit }));
  }
  const limited = batchInput({ draft_limit: 5 });
  assert(limited.mode === "drafts" && limited.limit === 5);
  const selected = batchInput({ ingredient_ids: [id] });
  assert(selected.mode === "drafts" && selected.ids?.[0] === id);
});
Deno.test("pipeline batches need no draft options and reject them", () => {
  assert(batchInput({ mode: "pipeline" }).mode === "pipeline");
  assert(batchInput({}).mode === "drafts");
  rejects(() => batchInput({ mode: "other" }));
  rejects(() => batchInput({ mode: "pipeline", draft_limit: 5 }));
  rejects(() =>
    batchInput({
      mode: "pipeline",
      ingredient_ids: ["10000000-0000-0000-0000-000000000001"],
    })
  );
});

const target = "10000000-0000-0000-0000-000000000001";
const other = "10000000-0000-0000-0000-000000000002";
const verified = [
  { id: target, inci_name: "Retinol" },
  { id: other, inci_name: "Niacinamide" },
];
const vocabulary = {
  tags: [{ type: "benefit", label: "Hydrating" }],
  functions: [{ code: "humectant", label: "Humectant" }],
};
const validate = (items: unknown[]) =>
  validateProposal(items, vocabulary, target, verified);

Deno.test("proposal source URLs are optional but must be safe", () => {
  const [item] = validate([{ kind: "alias", alias: " Vitamin A " }]);
  assert(item.alias === "Vitamin A" && !("source_url" in item));
  assert(
    validate([{ kind: "alias", alias: "Retinol", source_url: " " }])[0]
      .source_url === undefined,
  );
  assert(
    validate([{
      kind: "alias",
      alias: "Retinol",
      source_url: "https://example.test/page",
    }])[0].source_url === "https://example.test/page",
  );
  for (
    const source_url of [
      "javascript:alert(1)",
      "https://user:pass@example.test",
      42,
    ]
  ) rejects(() => validate([{ kind: "alias", alias: "Retinol", source_url }]));
});
Deno.test("proposal accepts every publishable kind with exact keys", () => {
  const items = validate([
    { kind: "identity", cas_no: "68-26-8", ec_no: "" },
    { kind: "alias", alias: "Vitamin A" },
    { kind: "profile", rating: "goodie", summary: "Renews skin" },
    { kind: "function", code: "humectant", label: "Humectant" },
    { kind: "tag", type: "origin", label: "Synthetic" },
    { kind: "tag", type: "flag", label: "May clog pores for some people" },
    { kind: "note", note_kind: "typical_concentration", body: "0.1-1%" },
    { kind: "note", note_kind: "how_it_works", body: "Binds", sort_order: 2 },
    {
      kind: "warning",
      warning_kind: "irritation",
      severity: "caution",
      message: "Can irritate at high strength",
    },
    {
      kind: "warning",
      warning_kind: "sun_sensitivity",
      scope: "pm",
      severity: "info",
      message: "Use at night",
    },
    {
      kind: "regulation",
      authority: "EU",
      status: "restricted",
      checked_at: "2026-12-01",
      max_concentration: "0.3%",
    },
    {
      kind: "interaction",
      other_ingredient_id: other.toUpperCase(),
      interaction_kind: "works_well",
      message: "Pairs well",
      extra: "dropped",
    },
  ]);
  assert(items.length === 12);
  assert(items[0].cas_no === "68-26-8" && !("ec_no" in items[0]));
  assert(items[7].sort_order === 2);
  assert(!("scope" in items[8]) && items[9].scope === "pm");
  assert(items[11].other_ingredient_id === other && !("extra" in items[11]));
});
Deno.test("proposal rejects invalid kinds, values, and pairings", () => {
  for (
    const item of [
      { kind: "summary", summary: "Retired kind" },
      { kind: "identity" },
      { kind: "function", code: "invented", label: "Invented" },
      { kind: "tag", type: "texture", label: "Silky" },
      { kind: "note", note_kind: "tip", body: "Retired kind" },
      { kind: "note", note_kind: "usage_tip", body: "Apply", sort_order: -1 },
      { kind: "warning", warning_kind: "sun", severity: "info", message: "x" },
      {
        kind: "warning",
        warning_kind: "body_area",
        scope: "scalp",
        severity: "info",
        message: "x",
      },
      {
        kind: "regulation",
        authority: "EU",
        status: "allowed",
        checked_at: "2026-02-30",
      },
      {
        kind: "interaction",
        other_ingredient_id: target,
        interaction_kind: "avoid",
        message: "Self",
      },
      {
        kind: "interaction",
        other_ingredient_id: "10000000-0000-0000-0000-000000000003",
        interaction_kind: "avoid",
        message: "Unverified",
      },
    ]
  ) rejects(() => validate([item]));
  rejects(() => validate([]));
});

Deno.test("draft sections parse, dedupe, and reject empty or unknown values", () => {
  assert(draftSections(undefined) === undefined);
  assert(draftSections(["quick_facts", "summary", "quick_facts"])?.join(",") === "quick_facts,summary");
  rejects(() => draftSections([]));
  rejects(() => draftSections(["identity"]));
  rejects(() => draftSections("summary"));
  const batch = batchInput({ sections: ["summary", "quick_facts"] });
  assert(batch.mode === "drafts" && batch.sections?.join(",") === "summary,quick_facts");
  rejects(() => batchInput({ mode: "pipeline", sections: ["summary"] }));
});
Deno.test("proposal section filter keeps only requested sections", () => {
  const items = validateProposal(
    [
      { kind: "profile", rating: "goodie", summary: "Summary" },
      { kind: "note", note_kind: "quick_fact", body: "Fact" },
      { kind: "note", note_kind: "usage_tip", body: "Tip" },
      { kind: "alias", alias: "Alias" },
      { kind: "function", code: "humectant", label: "Humectant" },
    ],
    vocabulary,
    target,
    verified,
    ["summary", "quick_facts"],
  );
  assert(items.length === 2);
  assert(items[0].kind === "profile" && items[1].note_kind === "quick_fact");
  rejects(() =>
    validateProposal(
      [{ kind: "alias", alias: "Alias" }],
      vocabulary,
      target,
      verified,
      ["summary"],
    )
  );
});
