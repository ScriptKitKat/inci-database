import { loadSection, loadProductDetail } from "@/lib/server/data";
import { ProductsList } from "./list";
import { ProductsWorkspace } from "./workspace";

export default async function Page({
  searchParams,
}: {
  searchParams: Promise<{ id?: string }>;
}) {
  const { id } = await searchParams;
  if (id)
    return <ProductsWorkspace data={await loadProductDetail(id)} id={id} />;
  return <ProductsList data={await loadSection("products")} />;
}
