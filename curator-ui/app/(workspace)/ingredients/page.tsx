import { loadSection, loadIngredientDetail } from "@/lib/server/data";
import { IngredientsList } from "./list";
import { IngredientsWorkspace } from "./workspace";

export default async function Page({
  searchParams,
}: {
  searchParams: Promise<{ id?: string }>;
}) {
  const { id } = await searchParams;
  if (id)
    return (
      <IngredientsWorkspace data={await loadIngredientDetail(id)} id={id} />
    );
  return <IngredientsList data={await loadSection("ingredients")} />;
}
