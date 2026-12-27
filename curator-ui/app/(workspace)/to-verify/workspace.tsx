"use client";
import {
  ingredientCosingRef,
  ingredientDisplayName,
} from "@/lib/shared/workspace";
import { autoVerifyCosing } from "@/app/actions";
import { useMutation } from "@/components/mutations";
import Link from "next/link";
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
        <h2>{ingredientDisplayName(ingredient.inci_name)}</h2>
        <button onClick={open}>AI Draft / Verify →</button>
      </div>
      <IngredientReferences ingredient={ingredient} data={data} />
      <VerifyIngredient data={data} ingredient={ingredient} onDraft={open} />
      <MergeIngredient ingredient={ingredient} data={data} />
    </section>
  );
}
function productCount(data: Snapshot, ingredientId: string) {
  const formulas = new Set(
    data.product_ingredients
      .filter((pi) => pi.ingredient_id === ingredientId)
      .map((pi) => pi.formula_id),
  );
  return new Set(
    data.product_formulas
      .filter((f) => formulas.has(f.id))
      .map((f) => f.product_id),
  ).size;
}
export function VerifyWorkspace({ data, id }: { data: Snapshot; id?: string }) {
  const batch = useMutation();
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
  return (
    <>
      <span className="eyebrow">EVIDENCE BEFORE ENRICHMENT</span>
      <h1>
        To Verify <span className="chip">{rows.length}</span>
      </h1>
      <p className="lede">
        Confirm that each ingredient exists before writing its story.
      </p>
      <button
        disabled={batch.pending || !rows.length}
        onClick={() => batch.run(() => autoVerifyCosing())}
      >
        Auto-verify with CosIng
      </button>
      {batch.feedback}
      {rows.length ? (
        <table>
          <thead>
            <tr>
              <th>Ingredient</th>
              <th>CosIng</th>
              <th>Products</th>
              <th>Created</th>
              <th>Action</th>
            </tr>
          </thead>
          <tbody>
            {rows.map((i) => {
              const cosingRef = ingredientCosingRef(i, data);
              return (
                <tr key={i.id}>
                  <td>
                    <Link href={"/to-verify?id=" + i.id}>
                      {ingredientDisplayName(i.inci_name)}
                    </Link>
                  </td>
                  <td>
                    {cosingRef
                      ? "Ref " + cosingRef
                      : "No CosIng reference"}
                  </td>
                  <td>{productCount(data, i.id)}</td>
                  <td>{new Date(i.created_at).toLocaleString()}</td>
                  <td>
                    <Link href={"/to-verify?id=" + i.id}>Verify →</Link>
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      ) : (
        <p className="empty">Every active ingredient has been verified.</p>
      )}
    </>
  );
}
