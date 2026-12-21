import { loadWorkspace } from "@/lib/server/data";
import { ProductsWorkspace } from "./workspace";
export default async function Page({
  searchParams,
}: {
  searchParams: Promise<{ id?: string }>;
}) {
  const [data, params] = await Promise.all([loadWorkspace(), searchParams]);
  return <ProductsWorkspace data={data} id={params.id} />;
}
