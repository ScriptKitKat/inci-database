import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { SubmissionsWorkspace } from "./workspace";
import { SubmissionsList } from "./list";
import { VerifyList } from "../to-verify/list";
import { callRpc } from "@/app/actions";
import type { SubmissionDetailData } from "@/lib/shared/detail-data";
import type { SectionData } from "@/lib/shared/section-data";
import type { Submission, Ingredient } from "@/lib/shared/types";

vi.mock("@/app/actions", () => ({
  callRpc: vi.fn(async () => ({ data: null })),
  retryAndRunWorker: vi.fn(),
  runWorker: vi.fn(),
  autoVerifyCosing: vi.fn(),
}));
vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: vi.fn() }) }));
vi.mock("./use-draft", () => ({
  useSubmissionDraft: (_id: string, initial: unknown) => ({
    draft: initial, dirty: false, saving: false, approving: false, error: "",
    flush: vi.fn(async () => true), update: vi.fn(),
  }),
}));
afterEach(() => { cleanup(); vi.clearAllMocks(); });

const ingredient: Ingredient = {
  id: "ingredient", inci_name: "Water", cosing_ref_no: null, cas_no: null, ec_no: null,
  verified_at: null, verified_by: null, merged_into_id: null, created_at: "2026-12-27",
};
const submission: Submission = {
  id: "flagged", brand_name: "Brand", product_name: "Flagged Cream", status: "ready",
  created_at: "2026-12-27", product_id: null, reject_reason: null, check_status: "flagged",
  flags_acknowledged_at: null,
  check_flags: [{ code: "prose_token", severity: "high", message: "Token looks like prose", token_positions: [0] }],
};
function detail(selected: Submission): SubmissionDetailData {
  return {
    submissions: [selected], submission_tokens: [{ id: "token", submission_id: selected.id,
      position: 0, raw_text: "Water", ingredient_id: null, suggested_ingredient_id: null,
      resolution: "new", evidence: {} }],
    submission_jobs: [], submission_photos: [], brands: [], products: [],
    ingredients: [ingredient], ingredient_aliases: [], audit_log: [],
  };
}

it("shows severity and message at submission and token level and requires acknowledgement", async () => {
  const { rerender } = render(<SubmissionsWorkspace id="flagged" data={detail(submission)} />);
  expect(screen.getAllByText("Token looks like prose")).toHaveLength(2);
  expect(screen.getAllByText("high")).toHaveLength(2);
  expect((screen.getByRole("button", { name: "Approve" }) as HTMLButtonElement).disabled).toBe(true);
  fireEvent.click(screen.getByRole("button", { name: "Acknowledge flags" }));
  await waitFor(() => expect(callRpc).toHaveBeenCalledWith("acknowledge_submission_flags", { p_id: "flagged" }));
  rerender(<SubmissionsWorkspace id="flagged" data={detail({ ...submission, flags_acknowledged_at: "2026-12-27" })} />);
  expect(screen.getByText("Flags acknowledged.")).toBeTruthy();
  expect((screen.getByRole("button", { name: "Approve" }) as HTMLButtonElement).disabled).toBe(false);
});

it("sorts flagged submissions first and filters to flagged", () => {
  const clean: Submission = { ...submission, id: "clean", product_name: "Clean Cream", check_status: "clean", check_flags: [] };
  render(<SubmissionsList data={{ submissions: [clean, submission], submission_jobs: [] }} />);
  expect(screen.getAllByRole("row")[1].textContent).toContain("Flagged Cream");
  fireEvent.click(screen.getByRole("checkbox", { name: "Flagged" }));
  expect(screen.queryByText("Clean Cream")).toBeNull();
  expect(screen.getByText("Flagged Cream")).toBeTruthy();
});

it("shows the originating submission beside an unverified ingredient", () => {
  const source = detail(submission);
  source.submission_tokens[0].ingredient_id = ingredient.id;
  const data: SectionData<"to-verify"> = {
    ingredients: [{ ...ingredient, origin_submission_id: submission.id }], submissions: source.submissions,
    product_ingredients: [], product_formulas: [], sources: [], ingredient_sources: [], audit_log: [],
  };
  render(<VerifyList data={data} />);
  expect(screen.getByRole("link", { name: "Brand · Flagged Cream" }).getAttribute("href")).toBe("/submissions?id=flagged");
});
