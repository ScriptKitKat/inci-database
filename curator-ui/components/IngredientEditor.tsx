"use client";
import type { IngredientDetailData } from "@/lib/shared/detail-data";
import { ingredientDisplayName } from "@/lib/shared/workspace";
import { useState } from "react";
import type { Ingredient } from "@/lib/shared/types";
import { sourceSupports } from "@/lib/shared/catalog";
import { RpcButton, RpcForm } from "./mutations";
import {
  IngredientDrawer,
  IngredientReferences,
  MergeIngredient,
  VerifyIngredient,
} from "./IngredientDrawer";
import { IngredientSections } from "./IngredientSections";
import { ActivityTimeline } from "./ActivityTimeline";
import { DeleteRecord } from "./DeleteRecord";

function Sources({
  ingredient,
  data,
}: {
  ingredient: Ingredient;
  data: IngredientDetailData;
}) {
  const url = (id: string) => data.sources.find((s) => s.id === id)?.url ?? "";
  const base = { p_ingredient_id: ingredient.id };
  return (
    <section className="panel">
      <h3>Sources</h3>
      {data.ingredient_sources
        .filter((s) => s.ingredient_id === ingredient.id)
        .map((row) => (
          <p key={`${row.source_id}-${row.supports}`}>
            <a href={url(row.source_id)} target="_blank" rel="noreferrer">
              {url(row.source_id)}
            </a>{" "}
            · {row.supports}{" "}
            <RpcButton
              name="remove_ingredient_source"
              params={{
                ...base,
                p_source_id: row.source_id,
                p_supports: row.supports,
              }}
            >
              Remove
            </RpcButton>
          </p>
        ))}
      <RpcForm
        name="add_ingredient_source"
        params={base}
        fields={[
          { name: "p_url", label: "URL", type: "url", required: true },
          { name: "p_title", label: "Title" },
          { name: "p_supports", label: "Supports", options: sourceSupports },
        ]}
        label="Add source"
      />
    </section>
  );
}
export function IngredientEditor({
  ingredient,
  data,
}: {
  ingredient: Ingredient;
  data: IngredientDetailData;
}) {
  const [drawer, setDrawer] = useState(false);
  return (
    <>
      <header className="toolbar">
        <h1>{ingredientDisplayName(ingredient.inci_name)}</h1>
        <button onClick={() => setDrawer(true)}>AI Draft / Verify →</button>
      </header>
      {ingredient.merged_into_id && (
        <p className="notice">
          Merged into{" "}
          {ingredientDisplayName(
            data.ingredients.find((i) => i.id === ingredient.merged_into_id)
              ?.inci_name ?? "Unknown ingredient",
          )}
          . This record is read-only.
        </p>
      )}
      {!ingredient.merged_into_id && (
        <>
          <VerifyIngredient data={data} ingredient={ingredient} />
          {ingredient.verified_at && (
            <details className="panel">
              <summary>Switch back to unverified</summary>
              <p>
                Remove the profile first. Existing evidence remains in the
                source history.
              </p>
              <RpcForm
                name="unverify_ingredient"
                params={{ p_id: ingredient.id }}
                fields={[{ name: "p_reason", label: "Reason", required: true }]}
                label="Unverify"
              />
            </details>
          )}
          <IngredientSections ingredient={ingredient} data={data} />
          <Sources ingredient={ingredient} data={data} />
          <MergeIngredient ingredient={ingredient} data={data} />
        </>
      )}
      <IngredientReferences ingredient={ingredient} data={data} />
      <DeleteRecord
        name="delete_ingredient"
        id={ingredient.id}
        label={ingredientDisplayName(ingredient.inci_name)}
        listHref="/ingredients"
        note="This permanently deletes the ingredient and its details. It is refused while the ingredient is used in a product formula or is a merge target; use Merge into instead."
      />
      <section className="panel">
        <h2>Activity</h2>
        <ActivityTimeline data={data} entityId={ingredient.id} />
      </section>
      {drawer && (
        <IngredientDrawer
          id={ingredient.id}
          data={data}
          onClose={() => setDrawer(false)}
        />
      )}
    </>
  );
}
