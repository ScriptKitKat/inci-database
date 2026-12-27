import {
  cleanup,
  fireEvent,
  render,
  screen,
  waitFor,
} from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { SubmissionsWorkspace } from "@/app/(workspace)/submissions/workspace";
import { RpcForm } from "./mutations";
import { DraftEditor } from "./DraftEditor";
import { ActivityTimeline } from "./ActivityTimeline";
import { callRpc } from "@/app/actions";
import { scopeOptions } from "@/lib/shared/catalog";
import type { Audit, Snapshot } from "@/lib/shared/types";
vi.mock("@/app/actions", () => ({
  callRpc: vi.fn(async () => ({ data: null })),
  runDrafts: vi.fn(),
  autoVerifyCosing: vi.fn(),
  retryAndRunWorker: vi.fn(),
  runWorker: vi.fn(),
}));
afterEach(() => {
  cleanup();
  vi.mocked(callRpc).mockClear();
});
function snapshot(): Snapshot {
  const ingredient = (id: string, inci_name: string) => ({
    id,
    inci_name,
    cosing_ref_no: null,
    cas_no: null,
    ec_no: null,
    verified_at: "2026-01-01",
    verified_by: null,
    merged_into_id: null,
    created_at: "2026-01-01",
  });
  return {
    brands: [],
    products: [],
    ingredients: [
      ingredient("retinol", "Retinol"),
      ingredient("niacinamide", "Niacinamide"),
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
it("controlled fields have precise accessible names and submit the edited RPC payload", async () => {
  render(
    <RpcForm
      name="upsert_ingredient_profile"
      params={{ p_ingredient_id: "ingredient" }}
      fields={[
        { name: "p_rating", label: "Rating", options: ["unrated", "goodie"] },
        { name: "p_summary", label: "Summary", required: true },
      ]}
    />,
  );
  fireEvent.change(screen.getByRole("combobox", { name: "Rating" }), {
    target: { value: "goodie" },
  });
  fireEvent.change(screen.getByLabelText("Summary", { exact: true }), {
    target: { value: "Reviewed summary" },
  });
  fireEvent.click(screen.getByRole("button", { name: "Save" }));
  await waitFor(() =>
    expect(callRpc).toHaveBeenCalledWith("upsert_ingredient_profile", {
      p_ingredient_id: "ingredient",
      p_rating: "goodie",
      p_summary: "Reviewed summary",
    }),
  );
});

it("keeps unsaved edits when a refreshed record supplies defaults", async () => {
  const form = (value: string) => (
    <RpcForm
      name="update_brand"
      params={{ p_id: "brand" }}
      fields={[{ name: "p_name", label: "Brand name", value }]}
    />
  );
  const { rerender } = render(form("Initial brand"));
  fireEvent.change(screen.getByLabelText("Brand name", { exact: true }), {
    target: { value: "Curator edit" },
  });
  rerender(form("Refreshed brand"));
  expect(screen.getByLabelText("Brand name", { exact: true })).toHaveProperty(
    "value",
    "Curator edit",
  );
});

it("names populated text areas without including their content in the label", () => {
  render(
    <RpcForm
      name="upsert_ingredient_profile"
      fields={[
        {
          name: "p_summary",
          label: "Profile summary",
          type: "textarea",
          value: "Existing evidence",
        },
      ]}
    />,
  );
  expect(
    screen.getByRole("textbox", { name: "Profile summary" }),
  ).toHaveProperty("value", "Existing evidence");
});

it("labeled scope options submit no scope for None / General", async () => {
  render(
    <RpcForm
      name="upsert_ingredient_warning"
      fields={[{ name: "p_scope", label: "Scope", options: scopeOptions }]}
    />,
  );
  expect(screen.getByRole("option", { name: "None / General" })).toHaveProperty(
    "value",
    "",
  );
  fireEvent.click(screen.getByRole("button", { name: "Save" }));
  await waitFor(() =>
    expect(callRpc).toHaveBeenCalledWith("upsert_ingredient_warning", {
      p_scope: null,
    }),
  );
});

it("draft editor blocks retired kinds and publishes added items with exact keys", async () => {
  render(
    <DraftEditor
      data={snapshot()}
      draft={{
        id: "draft",
        ingredient_id: "retinol",
        status: "pending",
        created_at: "2026-01-01",
        proposal: [
          { kind: "tip", body: "Retired kind" },
          {
            kind: "warning",
            warning_kind: "irritation",
            severity: "caution",
            message: "Can irritate at high strength",
          },
        ],
      }}
    />,
  );
  const publish = screen.getByRole("button", {
    name: "Publish accepted items",
  });
  expect(publish).toHaveProperty("disabled", true);
  expect(screen.getByRole("alert").textContent).toContain(
    'Unsupported item kind "tip"',
  );
  fireEvent.click(screen.getAllByRole("button", { name: "Remove item" })[0]);
  fireEvent.change(
    screen.getByRole("combobox", { name: "New item category" }),
    {
      target: { value: "alias" },
    },
  );
  fireEvent.click(screen.getByRole("button", { name: "+ Add item" }));
  expect(publish).toHaveProperty("disabled", true);
  fireEvent.change(screen.getByLabelText("Alias", { exact: true }), {
    target: { value: " Vitamin A " },
  });
  fireEvent.change(screen.getAllByLabelText("Source URL", { exact: true })[1], {
    target: { value: "https://example.test/retinol" },
  });
  fireEvent.click(publish);
  await waitFor(() =>
    expect(callRpc).toHaveBeenCalledWith("publish_ingredient_draft", {
      p_id: "draft",
      p_items: [
        {
          kind: "warning",
          warning_kind: "irritation",
          severity: "caution",
          message: "Can irritate at high strength",
        },
        {
          kind: "alias",
          alias: "Vitamin A",
          source_url: "https://example.test/retinol",
        },
      ],
    }),
  );
});

it("activity offers undo only for reversible entries that are not undone yet", async () => {
  const entry = (id: string, overrides: Partial<Audit>): Audit => ({
    id,
    entity_type: "ingredient_alias",
    entity_id: "alias",
    action: "add_alias",
    before: null,
    after: { id: "alias", ingredient_id: "retinol" },
    actor: null,
    reason: null,
    created_at: "2026-01-01",
    payload: {},
    ...overrides,
  });
  const data = snapshot();
  data.audit_log = [
    entry("reversible", {}),
    entry("reverted", {}),
    entry("undo", {
      action: "undo",
      payload: { reverted_audit_id: "reverted" },
    }),
    entry("merge", {
      entity_type: "ingredient",
      entity_id: "retinol",
      action: "merge",
    }),
  ];
  render(<ActivityTimeline data={data} entityId="retinol" />);
  expect(screen.getAllByRole("button", { name: "Undo" })).toHaveLength(1);
  expect(screen.getByText("Undone")).toBeTruthy();
  expect(screen.getByText("Not auto-reversible")).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "Undo" }));
  await waitFor(() =>
    expect(callRpc).toHaveBeenCalledWith("undo_audit_log_entry", {
      p_audit_id: "reversible",
    }),
  );
});

it("edits pending submission token text and preserves unsaved curator resolutions during rematching", async () => {
  const data = snapshot();
  data.submissions = [
    {
      id: "submission",
      brand_name: "Brand",
      product_name: "Cream",
      status: "ready",
      created_at: "2026-01-01",
      product_id: null,
      reject_reason: null,
    },
  ];
  data.submission_tokens = [
    {
      id: "token",
      submission_id: "submission",
      position: 0,
      raw_text: "RETINOL TYPO",
      ingredient_id: null,
      suggested_ingredient_id: null,
      resolution: "pending",
      evidence: null,
    },
  ];
  const { rerender } = render(
    <SubmissionsWorkspace data={data} id="submission" />,
  );
  const resolution = screen.getByRole("combobox", {
    name: "Resolution for RETINOL TYPO",
  });
  fireEvent.change(resolution, { target: { value: "junk" } });
  fireEvent.click(screen.getByRole("button", { name: "Re-run matcher" }));
  await waitFor(() =>
    expect(callRpc).toHaveBeenCalledWith("rematch_submission_tokens", {
      p_submission_id: "submission",
    }),
  );
  expect(resolution).toHaveProperty("value", "junk");
  data.submissions[0].status = "pending";
  rerender(<SubmissionsWorkspace data={data} id="submission" />);
  fireEvent.click(screen.getByRole("button", { name: "Edit" }));
  fireEvent.change(
    screen.getByRole("textbox", { name: "Ingredient label text" }),
    { target: { value: "RETINOL" } },
  );
  fireEvent.click(screen.getByRole("button", { name: "Save label" }));
  await waitFor(() =>
    expect(callRpc).toHaveBeenCalledWith("update_submission_token_text", {
      p_token_id: "token",
      p_raw_text: "RETINOL",
    }),
  );
  await waitFor(() =>
    expect(screen.queryByRole("button", { name: "Save label" })).toBeNull(),
  );
  data.submission_tokens[0] = {
    ...data.submission_tokens[0],
    raw_text: "RETINOL",
    suggested_ingredient_id: "retinol",
  };
  rerender(<SubmissionsWorkspace data={data} id="submission" />);
  expect(
    screen.getByRole("combobox", { name: "Link to ingredient…" }),
  ).toHaveProperty("value", "Retinol");
});

it("reorders submission ingredients optimistically and reverts when saving fails", async () => {
  const data = snapshot();
  data.submissions = [
    {
      id: "submission",
      brand_name: "Brand",
      product_name: "Cream",
      status: "ready",
      created_at: "2026-01-01",
      product_id: null,
      reject_reason: null,
    },
  ];
  const token = (id: string, position: number, raw_text: string) => ({
    id,
    submission_id: "submission",
    position,
    raw_text,
    ingredient_id: null,
    suggested_ingredient_id: null,
    resolution: "pending",
    evidence: null,
  });
  data.submission_tokens = [
    token("water", 0, "Water"),
    token("glycerin", 2, "Glycerin"),
    token("retinol", 5, "Retinol"),
  ];
  render(<SubmissionsWorkspace data={data} id="submission" />);
  const labels = () =>
    screen
      .getAllByRole("row")
      .slice(1)
      .map((row) => row.textContent?.match(/\d+\.\s+([A-Za-z]+)/)?.[1]);
  expect(labels()).toEqual(["Water", "Glycerin", "Retinol"]);
  expect(
    screen.getByRole("button", { name: "Move Water up" }),
  ).toHaveProperty("disabled", true);
  fireEvent.click(screen.getByRole("button", { name: "Move Retinol up" }));
  await waitFor(() =>
    expect(callRpc).toHaveBeenCalledWith("reorder_submission_tokens", {
      p_submission_id: "submission",
      p_token_ids: ["water", "retinol", "glycerin"],
    }),
  );
  await waitFor(() =>
    expect(labels()).toEqual(["Water", "Retinol", "Glycerin"]),
  );
  const rows = screen.getAllByRole("row").slice(1);
  const handle = screen.getByRole("button", {
    name: "Drag Glycerin to reorder",
  });
  const dataTransfer = { setData: vi.fn(), effectAllowed: "", dropEffect: "" };
  fireEvent.dragStart(handle, { dataTransfer });
  fireEvent.dragOver(rows[0], { dataTransfer });
  fireEvent.drop(rows[0], { dataTransfer });
  await waitFor(() =>
    expect(callRpc).toHaveBeenLastCalledWith("reorder_submission_tokens", {
      p_submission_id: "submission",
      p_token_ids: ["glycerin", "water", "retinol"],
    }),
  );
  await waitFor(() =>
    expect(labels()).toEqual(["Glycerin", "Water", "Retinol"]),
  );
  vi.mocked(callRpc).mockResolvedValueOnce({ error: "reorder failed" });
  fireEvent.keyDown(
    screen.getByRole("button", { name: "Drag Glycerin to reorder" }),
    { key: "ArrowDown" },
  );
  await waitFor(() =>
    expect(screen.getByRole("alert").textContent).toBe("reorder failed"),
  );
  expect(labels()).toEqual(["Glycerin", "Water", "Retinol"]);
});
