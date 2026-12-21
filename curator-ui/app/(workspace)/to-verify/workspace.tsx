"use client";
import { useState } from "react";
import { callRpc } from "@/app/actions";
import type { Ingredient, Snapshot } from "@/lib/shared/types";
import {
  IngredientDrawer,
  IngredientReferences,
  MergeIngredient,
} from "@/components/IngredientDrawer";
import { useMutation } from "@/components/mutations";
function VerifyCard({
  ingredient,
  data,
  open,
}: {
  ingredient: Ingredient;
  data: Snapshot;
  open: () => void;
}) {
  const mutation = useMutation();
  return (
    <section className="panel">
      <div className="toolbar">
        <h2>{ingredient.inci_name}</h2>
        <button onClick={open}>AI Draft / Verify →</button>
      </div>
      <IngredientReferences ingredient={ingredient} data={data} />
      <form
        className="stack"
        onSubmit={(e) => {
          e.preventDefault();
          const native = e.nativeEvent as SubmitEvent;
          const runDraft =
            (native.submitter as HTMLButtonElement)?.value === "draft";
          const form = new FormData(e.currentTarget);
          mutation.run(
            () =>
              callRpc("verify_ingredient", {
                p_id: ingredient.id,
                p_source_url: form.get("source"),
                p_cosing_ref_no: form.get("ref") || null,
              }),
            () => {
              if (runDraft) open();
            },
          );
        }}
      >
        <div className="grid">
          <label>
            Existence source URL
            <input name="source" type="url" required />
          </label>
          <label>
            CosIng reference
            <input name="ref" defaultValue={ingredient.cosing_ref_no ?? ""} />
          </label>
        </div>
        <div className="row">
          <button disabled={mutation.pending}>Verify</button>
          <button className="primary" value="draft" disabled={mutation.pending}>
            Verify + Run AI Draft →
          </button>
        </div>
        {mutation.feedback}
      </form>
      <MergeIngredient ingredient={ingredient} data={data} />
    </section>
  );
}
export function VerifyWorkspace({ data }: { data: Snapshot }) {
  const [drawer, setDrawer] = useState<string | null>(null);
  const rows = data.ingredients.filter(
    (i) => !i.verified_at && !i.merged_into_id,
  );
  return (
    <>
      <span className="eyebrow">EVIDENCE BEFORE ENRICHMENT</span>
      <h1>
        To Verify <span className="chip">{rows.length}</span>
      </h1>
      <p className="lede">
        Confirm that each ingredient exists before writing its story.
      </p>
      {rows.map((i) => (
        <VerifyCard
          key={i.id}
          ingredient={i}
          data={data}
          open={() => setDrawer(i.id)}
        />
      ))}
      {!rows.length && (
        <p className="empty">Every active ingredient has been verified.</p>
      )}
      {drawer && (
        <IngredientDrawer
          id={drawer}
          data={data}
          onClose={() => setDrawer(null)}
        />
      )}
    </>
  );
}
