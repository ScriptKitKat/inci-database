"use client";
import type { IngredientDetailData } from "@/lib/shared/detail-data";
import { IngredientEditor } from "@/components/IngredientEditor";

import Link from "next/link";
export function IngredientsWorkspace({
  data,
  id,
}: {
  data: IngredientDetailData;
  id: string;
}) {
  const selected = data.ingredients.find((i) => i.id === id);
  if (selected)
    return (
      <>
        <Link href="/ingredients">← All ingredients</Link>
        <IngredientEditor key={selected.id} ingredient={selected} data={data} />
      </>
    );
  return null;
}
