import {
  act,
  cleanup,
  fireEvent,
  render,
  screen,
  waitFor,
} from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { SubmissionsWorkspace } from "@/app/(workspace)/submissions/workspace";
import { RpcForm } from "./mutations";
import { DraftEditor } from "./DraftEditor";
import { ActivityTimeline } from "./ActivityTimeline";
import { callRpc, approveSubmissionDraft } from "@/app/actions";
import { scopeOptions } from "@/lib/shared/catalog";
import type { Audit, Snapshot } from "@/lib/shared/types";
vi.mock("@/app/actions", () => ({
  callRpc: vi.fn(async () => ({ data: null })),
  approveSubmissionDraft: vi.fn(async () => ({ data: null })),
  runDrafts: vi.fn(),
  autoVerifyCosing: vi.fn(),
  retryAndRunWorker: vi.fn(),
  runWorker: vi.fn(),
}));
const navigation = vi.hoisted(() => ({ refresh: vi.fn() }));
vi.mock("next/navigation", () => ({
  useRouter: () => navigation,
}));
const saveDraft = vi.fn<
  (
    url: string,
    options: { body: string },
  ) => Promise<{ ok: boolean; json: () => Promise<{ data: null }> }>
>(async () => ({ ok: true, json: async () => ({ data: null }) }));
beforeEach(() => {
  window.localStorage.clear();
  vi.stubGlobal("fetch", saveDraft);
  saveDraft.mockClear();
  navigation.refresh.mockClear();
  vi.mocked(approveSubmissionDraft)
    .mockReset()
    .mockResolvedValue({ data: null });
});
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

function submissionFixture() {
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
    {
      id: "other",
      brand_name: "Other",
      product_name: "Other cream",
      status: "ready",
      created_at: "2026-01-01",
      product_id: null,
      reject_reason: null,
    },
  ];
  data.submission_tokens = ["Water", "Glycerin", "Retinol"].map(
    (raw_text, position) => ({
      id: raw_text.toLowerCase(),
      submission_id: "submission",
      position: position * 2,
      raw_text,
      ingredient_id: null,
      suggested_ingredient_id: null,
      resolution: "new",
      evidence: null,
    }),
  );
  return data;
}
const rowLabels = () =>
  screen
    .getAllByRole("row")
    .slice(1)
    .map((row) => row.textContent?.match(/\d+\.\s+([A-Za-z]+)/)?.[1]);

it("reorders with buttons, dragging and arrow keys, edits, deletes, and adds locally", () => {
  render(<SubmissionsWorkspace data={submissionFixture()} id="submission" />);
  fireEvent.click(screen.getByRole("button", { name: "Move Retinol up" }));
  expect(rowLabels()).toEqual(["Water", "Retinol", "Glycerin"]);
  const dataTransfer = { setData: vi.fn(), effectAllowed: "", dropEffect: "" };
  fireEvent.dragStart(
    screen.getByRole("button", { name: "Drag Glycerin to reorder" }),
    { dataTransfer },
  );
  fireEvent.drop(screen.getAllByRole("row")[1], { dataTransfer });
  expect(rowLabels()).toEqual(["Glycerin", "Water", "Retinol"]);
  fireEvent.keyDown(
    screen.getByRole("button", { name: "Drag Glycerin to reorder" }),
    { key: "ArrowDown" },
  );
  expect(rowLabels()).toEqual(["Water", "Glycerin", "Retinol"]);
  fireEvent.click(screen.getAllByRole("button", { name: "Edit" })[0]);
  fireEvent.change(
    screen.getByRole("textbox", { name: "Ingredient label text" }),
    { target: { value: "Water edited" } },
  );
  fireEvent.click(screen.getByRole("button", { name: "Save label" }));
  fireEvent.click(screen.getByRole("button", { name: "Delete Glycerin" }));
  fireEvent.change(
    screen.getByRole("textbox", { name: "New ingredient label text" }),
    { target: { value: "Added" } },
  );
  fireEvent.click(screen.getByRole("button", { name: "+ Add ingredient" }));
  expect(rowLabels()).toEqual(["Water", "Retinol", "Added"]);
  expect(screen.getByText("Unsaved edits")).toBeTruthy();
  expect(callRpc).not.toHaveBeenCalled();
  expect(saveDraft).not.toHaveBeenCalled();
});

it("approves the final order, labels, additions, deletions, matches, resolutions and identity in one batch", async () => {
  const data = submissionFixture();
  render(<SubmissionsWorkspace data={data} id="submission" />);
  fireEvent.click(screen.getByRole("button", { name: "Move Retinol up" }));
  fireEvent.change(
    screen.getByRole("combobox", { name: "Resolution for Retinol" }),
    { target: { value: "junk" } },
  );
  fireEvent.click(screen.getByRole("button", { name: "Delete Glycerin" }));
  fireEvent.click(screen.getAllByRole("button", { name: "Edit" })[0]);
  fireEvent.change(
    screen.getByRole("textbox", { name: "Ingredient label text" }),
    { target: { value: "Label edited" } },
  );
  fireEvent.click(screen.getByRole("button", { name: "Save label" }));
  const picker = screen.getAllByRole("combobox", {
    name: "Link to ingredient…",
  })[0];
  fireEvent.focus(picker);
  fireEvent.change(picker, { target: { value: "Niacinamide" } });
  fireEvent.keyDown(picker, { key: "Enter" });
  fireEvent.change(
    screen.getByRole("textbox", { name: "New ingredient label text" }),
    { target: { value: "Added" } },
  );
  fireEvent.click(screen.getByRole("button", { name: "+ Add ingredient" }));
  fireEvent.change(screen.getByRole("textbox", { name: "Product name" }), {
    target: { value: "Edited cream" },
  });
  fireEvent.change(screen.getByRole("textbox", { name: "Barcode" }), {
    target: { value: "123" },
  });
  fireEvent.click(screen.getByRole("button", { name: "Approve" }));
  await waitFor(() => expect(approveSubmissionDraft).toHaveBeenCalledTimes(1));
  expect(approveSubmissionDraft).toHaveBeenCalledWith(
    "submission",
    expect.objectContaining({
      draft: expect.objectContaining({
        productName: "Edited cream",
        barcode: "123",
        tokens: [
          expect.objectContaining({
            id: "water",
            raw_text: "Label edited",
            position: 0,
            resolution: "matched",
            ingredient_id: "niacinamide",
          }),
          expect.objectContaining({
            id: "retinol",
            position: 1,
            resolution: "junk",
            ingredient_id: null,
          }),
          expect.objectContaining({
            raw_text: "Added",
            position: 2,
            resolution: "new",
            ingredient_id: null,
          }),
        ],
      }),
    }),
  );
  expect(saveDraft).not.toHaveBeenCalled();
  expect(callRpc).not.toHaveBeenCalled();
  await waitFor(() => expect(screen.queryByText("Unsaved edits")).toBeNull());
});

it("keeps local changes after failed approval and retries them", async () => {
  vi.mocked(approveSubmissionDraft).mockResolvedValueOnce({
    error: "approval failed",
  });
  render(<SubmissionsWorkspace data={submissionFixture()} id="submission" />);
  fireEvent.click(screen.getByRole("button", { name: "Delete Retinol" }));
  fireEvent.click(screen.getByRole("button", { name: "Approve" }));
  await waitFor(() => expect(screen.getByText("approval failed")).toBeTruthy());
  expect(rowLabels()).toEqual(["Water", "Glycerin"]);
  expect(screen.getByText("Unsaved edits")).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "Approve" }));
  await waitFor(() => expect(approveSubmissionDraft).toHaveBeenCalledTimes(2));
  expect(vi.mocked(approveSubmissionDraft).mock.calls[0]).toEqual(
    vi.mocked(approveSubmissionDraft).mock.calls[1],
  );
});

it("deduplicates hidden, pagehide and submission switch flushes and does nothing when clean", async () => {
  const data = submissionFixture();
  const { rerender, unmount } = render(
    <SubmissionsWorkspace data={data} id="submission" />,
  );
  fireEvent(window, new Event("pagehide"));
  expect(saveDraft).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button", { name: "Delete Retinol" }));
  act(() => {
    Object.defineProperty(document, "visibilityState", {
      configurable: true,
      value: "hidden",
    });
    document.dispatchEvent(new Event("visibilitychange"));
    window.dispatchEvent(new Event("pagehide"));
  });
  rerender(<SubmissionsWorkspace data={data} id="other" />);
  await waitFor(() => expect(saveDraft).toHaveBeenCalledTimes(1));
  expect(saveDraft).toHaveBeenCalledWith(
    "/api/submissions/submission/draft",
    expect.objectContaining({ method: "POST", keepalive: true }),
  );
  expect(
    JSON.parse(saveDraft.mock.calls[0][1].body).draft.tokens.map(
      (token: { position: number }) => token.position,
    ),
  ).toEqual([0, 1]);
  unmount();
  expect(saveDraft).toHaveBeenCalledTimes(1);
  Object.defineProperty(document, "visibilityState", {
    configurable: true,
    value: "visible",
  });
});

it("flushes on unmount alone and Save draft saves without approval", async () => {
  const first = render(
    <SubmissionsWorkspace data={submissionFixture()} id="submission" />,
  );
  fireEvent.click(screen.getByRole("button", { name: "Delete Retinol" }));
  fireEvent.click(screen.getByRole("button", { name: "Save draft" }));
  await waitFor(() => expect(screen.queryByText("Unsaved edits")).toBeNull());
  fireEvent(window, new Event("pagehide"));
  expect(saveDraft).toHaveBeenCalledTimes(1);
  expect(navigation.refresh).toHaveBeenCalledTimes(1);
  fireEvent.click(screen.getByRole("button", { name: "Delete Water" }));
  first.unmount();
  await waitFor(() => expect(saveDraft).toHaveBeenCalledTimes(2));
  expect(approveSubmissionDraft).not.toHaveBeenCalled();
});

it("refreshes server verification only after a successful draft save", async () => {
  saveDraft.mockResolvedValueOnce({
    ok: false,
    json: async () => ({ data: null, error: "Could not save draft" }),
  });
  render(<SubmissionsWorkspace data={submissionFixture()} id="submission" />);
  fireEvent.click(screen.getByRole("button", { name: "Delete Retinol" }));
  fireEvent.click(screen.getByRole("button", { name: "Save draft" }));
  await waitFor(() => expect(screen.getByText("Could not save draft")).toBeTruthy());
  expect(navigation.refresh).not.toHaveBeenCalled();
  expect(screen.getByText("Unsaved edits")).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "Save draft" }));
  await waitFor(() => expect(screen.queryByText("Unsaved edits")).toBeNull());
  expect(navigation.refresh).toHaveBeenCalledTimes(1);
});

it("renders unavailable photos without broken images and still approves a submission", async () => {
  const data = submissionFixture();
  data.submission_tokens[2] = {
    ...data.submission_tokens[2],
    ingredient_id: "retinol",
    resolution: "matched",
  };
  data.submission_photos = [
    {
      submission_id: "submission",
      storage_path: "front.jpg",
      sort_order: 0,
      url: null,
    },
    { submission_id: "submission", storage_path: "label.jpg", sort_order: 1 },
  ];
  render(<SubmissionsWorkspace data={data} id="submission" />);
  expect(screen.getAllByText("Photo unavailable")).toHaveLength(2);
  expect(screen.queryAllByRole("img")).toHaveLength(0);
  expect(screen.getByText("Front", { selector: "figcaption" })).toBeTruthy();
  expect(
    screen.getByText("Ingredient label", { selector: "figcaption" }),
  ).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "Approve" }));
  await waitFor(() => expect(approveSubmissionDraft).toHaveBeenCalledTimes(1));
});

it("opens ingredient review through a scoped route while preserving local submission edits", () => {
  const data = submissionFixture();
  data.submission_tokens[2] = {
    ...data.submission_tokens[2],
    ingredient_id: "retinol",
    resolution: "matched",
  };
  const view = render(<SubmissionsWorkspace data={data} id="submission" />);
  expect(
    screen
      .getByRole("link", { name: "AI Draft / Verify →" })
      .getAttribute("href"),
  ).toBe("/submissions?id=submission&ingredient=retinol");
  fireEvent.change(screen.getByRole("textbox", { name: "Product name" }), {
    target: { value: "Unsaved product name" },
  });
  view.rerender(
    <SubmissionsWorkspace data={data} id="submission">
      <div role="dialog">Ingredient review</div>
    </SubmissionsWorkspace>,
  );
  expect(screen.getByRole("dialog").textContent).toBe("Ingredient review");
  expect(screen.getByRole("textbox", { name: "Product name" })).toHaveProperty(
    "value",
    "Unsaved product name",
  );
});

it("shows the duplicate ingredient warning only while a submission is editable", () => {
  const ready = submissionFixture();
  render(<SubmissionsWorkspace data={ready} id="submission" />);
  expect(screen.getByRole("alert").textContent).toBe(
    "Check duplicate ingredients: Retinol",
  );
  cleanup();
  const approved = submissionFixture();
  approved.submissions[0] = {
    ...approved.submissions[0],
    status: "approved",
  };
  render(<SubmissionsWorkspace data={approved} id="submission" />);
  expect(screen.queryByText(/Check duplicate ingredients/)).toBeNull();
});
