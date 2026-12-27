"use client";
import {
  IngredientDrawer,
  IngredientReferences,
  MergeIngredient,
  VerifyIngredient,
} from "@/components/IngredientDrawer";
import { renameIngredient } from "@/app/actions";
import { useMutation } from "@/components/mutations";
import type { Ingredient, Snapshot } from "@/lib/shared/types";
import { ingredientDisplayName } from "@/lib/shared/workspace";
import Link from "next/link";
import { useState } from "react";
import { VerifyList } from "./list";
function RenameIngredient({ ingredient }: { ingredient: Ingredient }) {
  const [name, setName] = useState(ingredient.inci_name);
  const [saveAlias, setSaveAlias] = useState(true);
  const mutation = useMutation();
  const next = name.trim();
  const unchanged = !next || next === ingredient.inci_name.trim();
  return (
    <form
      className="stack"
      onSubmit={(event) => {
        event.preventDefault();
        if (!unchanged)
          mutation.run(() => renameIngredient(ingredient.id, next, saveAlias));
      }}
    >
      <label>
        INCI name
        <input
          aria-label="INCI name"
          value={name}
          onChange={(event) => setName(event.target.value)}
        />
      </label>
      <label className="check">
        <input
          type="checkbox"
          checked={saveAlias}
          onChange={(event) => setSaveAlias(event.target.checked)}
        />
        Save current name as alias
      </label>
      <div>
        <button className="primary" disabled={unchanged || mutation.pending}>
          {mutation.pending ? "Saving…" : "Save name"}
        </button>
      </div>
      {mutation.feedback}
    </form>
  );
}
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
      <RenameIngredient key={ingredient.id} ingredient={ingredient} />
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
