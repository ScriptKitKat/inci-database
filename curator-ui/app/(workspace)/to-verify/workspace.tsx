"use client";
import {
  IngredientDrawer,
  IngredientReferences,
  MergeIngredient,
  VerifyIngredient,
} from "@/components/IngredientDrawer";
import type { Ingredient, Snapshot } from "@/lib/shared/types";
import { ingredientDisplayName } from "@/lib/shared/workspace";
import Link from "next/link";
import { useState } from "react";
import { VerifyList } from "./list";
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
        <h2>{ingredientDisplayName(ingredient.inci_name)}</h2>
        <button onClick={open}>AI Draft / Verify →</button>
      </div>
      <IngredientReferences ingredient={ingredient} data={data} />
      <VerifyIngredient data={data} ingredient={ingredient} onDraft={open} />
      <MergeIngredient ingredient={ingredient} data={data} />
    </section>
  );
}
export function VerifyWorkspace({ data, id }: { data: Snapshot; id?: string }) {
  const [drawer, setDrawer] = useState<string | null>(null);
  const rows = data.ingredients
    .filter((i) => !i.verified_at && !i.merged_into_id)
    .sort((a, b) => a.created_at.localeCompare(b.created_at));
  const selected = rows.find((i) => i.id === id);
  if (selected)
    return (
      <>
        <p>
          <Link href="/to-verify">← Back to To Verify</Link>
        </p>
        <span className="eyebrow">EVIDENCE BEFORE ENRICHMENT</span>
        <h1>{ingredientDisplayName(selected.inci_name)}</h1>
        <VerifyCard
          ingredient={selected}
          data={data}
          open={() => setDrawer(selected.id)}
        />
        {drawer && (
          <IngredientDrawer
            id={drawer}
            data={data}
            onClose={() => setDrawer(null)}
          />
        )}
      </>
    );
  return <VerifyList data={data} />;
}
