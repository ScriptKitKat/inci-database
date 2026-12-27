"use client";
import { IngredientEditor } from "@/components/IngredientEditor";
import type { Snapshot } from "@/lib/shared/types";
import Link from "next/link";
import { IngredientsList } from "./list";
export function IngredientsWorkspace({
  data,
  id,
}: {
  data: Snapshot;
  id?: string;
}) {
  const selected = data.ingredients.find((i) => i.id === id);
  if (selected)
    return (
      <>
        <Link href="/ingredients">← All ingredients</Link>
        <IngredientEditor key={selected.id} ingredient={selected} data={data} />
      </>
    );
  return <IngredientsList data={data} />;
}
