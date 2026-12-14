import "@testing-library/jest-dom/vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { IngredientTags } from "./IngredientTags";
import type { IngredientTag, IngredientTagCatalogEntry } from "@/lib/types";

const mocks = vi.hoisted(() => ({ edit: vi.fn(), refresh: vi.fn() }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: mocks.refresh }) }));
vi.mock("@/app/ingredient-workspace-actions", () => ({ editIngredientAction: mocks.edit }));
const catalog: IngredientTagCatalogEntry[] = [
  { slug: "fragrance_allergen", label: "Fragrance allergen", kind: "watch", active: true },
  { slug: "hydrating", label: "Hydrating", kind: "active", active: true },
  { slug: "old_tag", label: "Old tag", kind: "watch", active: false },
];
const draft: IngredientTag = {
  tag: "fragrance_allergen", origin: "import", review_status: "draft", reviewed_by: null, reviewed_at: null, review_note: null,
  source: { name: "Commission Regulation (EU) 2023/1545", url: "https://eur-lex.europa.eu/eli/reg/2023/1545/oj", reference: "Annex III: Linalool" },
};
const published: IngredientTag = { tag: "hydrating", origin: "curator", review_status: "published", reviewed_by: "Reviewer", reviewed_at: "2026-12-13T00:00:00Z", review_note: null, source: { name: "CosIng", reference: "Glycerin" } };
afterEach(cleanup);
beforeEach(() => { vi.resetAllMocks(); mocks.edit.mockResolvedValue({ ok: true }); });
function open(tags: IngredientTag[] = [draft, published], retired = false) {
  render(<IngredientTags ingredientId="i1" retired={retired} tags={tags} catalog={catalog} />);
}
async function saved() { await waitFor(() => expect(mocks.refresh).toHaveBeenCalled()); }

it("lists draft and published tags with origin, status and source", () => {
  open();
  const [first, second] = screen.getAllByRole("listitem");
  expect(first).toHaveTextContent("Fragrance allergen (watch) · Draft · EU list import");
  expect(first).toHaveTextContent("Source: Commission Regulation (EU) 2023/1545 · https://eur-lex.europa.eu/eli/reg/2023/1545/oj · Annex III: Linalool");
  expect(within(first).getByRole("link")).toHaveAttribute("href", "https://eur-lex.europa.eu/eli/reg/2023/1545/oj");
  expect(second).toHaveTextContent("Hydrating (active) · Published by Reviewer · Curator");
  expect(within(second).queryByRole("button", { name: "Publish hydrating" })).toBeNull();
  expect(within(second).queryByRole("button", { name: "Remove draft hydrating" })).toBeNull();
});

it("shows reviewed_by and review rationale on AI-published tags and rejected drafts", () => {
  open([
    { ...published, origin: "import", reviewed_by: "ai-review", review_note: "Listed as a humectant in CosIng" },
    { ...draft, review_note: "Not an Annex III fragrance allergen" },
  ]);
  const [aiPublished, rejectedDraft] = screen.getAllByRole("listitem");
  expect(aiPublished).toHaveTextContent("Published by ai-review");
  expect(aiPublished).toHaveTextContent("Review rationale: Listed as a humectant in CosIng");
  expect(rejectedDraft).toHaveTextContent("Draft");
  expect(rejectedDraft).toHaveTextContent("AI review rejected: Not an Annex III fragrance allergen");
});

it("shows the empty state", () => {
  open([]); expect(screen.getByText("No tags yet.")).toBeTruthy();
});

it("offers only active catalog tags", () => {
  open([]);
  const options = within(screen.getByLabelText("Tag")).getAllByRole("option").map((option) => option.textContent);
  expect(options).toEqual(["Choose a tag", "Fragrance allergen (watch)", "Hydrating (active)"]);
});

it("adds a draft tag with its source", async () => {
  open([]);
  fireEvent.change(screen.getByLabelText("Tag"), { target: { value: "hydrating" } });
  fireEvent.change(screen.getByLabelText("Source name"), { target: { value: "CosIng" } });
  fireEvent.change(screen.getByLabelText("Source reference"), { target: { value: "Glycerin" } });
  fireEvent.click(screen.getByRole("button", { name: "Save tag draft" })); await saved();
  expect(mocks.edit).toHaveBeenCalledWith("i1", { kind: "upsertTag", tag: "hydrating", source: { name: "CosIng", url: "", reference: "Glycerin" } });
  expect(screen.getByRole("status")).toHaveTextContent("Tag draft saved.");
  expect(screen.getByLabelText("Tag")).toHaveValue("");
});

it("edits a published tag and warns that it returns to draft", async () => {
  open();
  fireEvent.click(screen.getByRole("button", { name: "Edit hydrating" }));
  expect(screen.getByRole("group", { name: "Edit hydrating tag" })).toBeTruthy();
  expect(screen.getByLabelText("Source name")).toHaveValue("CosIng");
  expect(screen.getByText(/Saving moves this published tag back to draft/)).toBeTruthy();
  fireEvent.change(screen.getByLabelText("Source URL"), { target: { value: "https://ec.europa.eu/growth/tools-databases/cosing/" } });
  fireEvent.click(screen.getByRole("button", { name: "Save tag draft" })); await saved();
  expect(mocks.edit).toHaveBeenCalledWith("i1", { kind: "upsertTag", tag: "hydrating", source: { name: "CosIng", url: "https://ec.europa.eu/growth/tools-databases/cosing/", reference: "Glycerin" } });
});

it.each([
  ["Publish fragrance_allergen", { kind: "publishTag", tag: "fragrance_allergen" }, "Tag published."],
  ["Remove draft fragrance_allergen", { kind: "removeTag", tag: "fragrance_allergen" }, "Draft tag removed."],
  ["Unpublish hydrating", { kind: "unpublishTag", tag: "hydrating" }, "Tag moved back to draft."],
])("%s", async (button, edit, status) => {
  open(); fireEvent.click(screen.getByRole("button", { name: button })); await saved();
  expect(mocks.edit).toHaveBeenCalledWith("i1", edit);
  expect(screen.getByRole("status")).toHaveTextContent(status);
});

it("shows server refusals such as a missing citation", async () => {
  mocks.edit.mockResolvedValue({ ok: false, error: "the fragrance_allergen tag needs a cited source with a url or reference before publishing" });
  open(); fireEvent.click(screen.getByRole("button", { name: "Publish fragrance_allergen" }));
  expect(await screen.findByRole("alert")).toHaveTextContent("needs a cited source");
  expect(mocks.refresh).not.toHaveBeenCalled();
});

it("keeps inactive tags visible but not editable or publishable", () => {
  open([{ ...draft, tag: "old_tag" }]);
  expect(screen.getByRole("listitem")).toHaveTextContent("Old tag (watch) · inactive · Draft");
  expect(screen.queryByRole("button", { name: "Edit old_tag" })).toBeNull();
  expect(screen.queryByRole("button", { name: "Publish old_tag" })).toBeNull();
  expect(screen.getByRole("button", { name: "Remove draft old_tag" })).toBeTruthy();
});

it("hides drafting and publishing on retired ingredients", () => {
  open([draft, published], true);
  expect(screen.getByText("Retired ingredients cannot be tagged.")).toBeTruthy();
  expect(screen.queryByRole("button", { name: "Save tag draft" })).toBeNull();
  expect(screen.queryByRole("button", { name: "Publish fragrance_allergen" })).toBeNull();
  expect(screen.getByRole("button", { name: "Unpublish hydrating" })).toBeTruthy();
});
