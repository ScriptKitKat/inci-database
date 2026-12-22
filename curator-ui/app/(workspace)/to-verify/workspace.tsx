"use client";
import { useState } from "react";
import type { Ingredient, Snapshot } from "@/lib/shared/types";
import {
  IngredientDrawer,
  IngredientReferences,
  MergeIngredient,
  VerifyIngredient,
} from "@/components/IngredientDrawer";
function VerifyCard({
  ingredient,
  data,
  open,
}: {
  ingredient: Ingredient;
  data: Snapshot;
  open: () => void;
}) {
  return (
    <section className="panel">
      <div className="toolbar">
        <h2>{ingredient.inci_name}</h2>
        <button onClick={open}>AI Draft / Verify →</button>
      </div>
      <IngredientReferences ingredient={ingredient} data={data} />
      <VerifyIngredient ingredient={ingredient} onDraft={open} />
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
