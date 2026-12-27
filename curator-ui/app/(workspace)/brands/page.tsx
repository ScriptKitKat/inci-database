import { loadSection, loadBrandDetail } from "@/lib/server/data";
import { BrandsList } from "./list";
import { BrandsWorkspace } from "./workspace";

export default async function Page({
  searchParams,
}: {
  searchParams: Promise<{ id?: string }>;
}) {
  const { id } = await searchParams;
  if (id) return <BrandsWorkspace data={await loadBrandDetail(id)} id={id} />;
  return <BrandsList data={await loadSection("brands")} />;
}
