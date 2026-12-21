import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { expect, it, vi } from "vitest";
import { RpcForm } from "./mutations";
import { callRpc } from "@/app/actions";
vi.mock("@/app/actions", () => ({
  callRpc: vi.fn(async () => ({ data: null })),
}));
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
  fireEvent.change(
    screen.getByRole("combobox", { name: "Rating" }),
    { target: { value: "goodie" } },
  );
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
