import { loadWorkspace } from "@/lib/server/data";
import { VerifyWorkspace } from "./workspace";
export default async function Page({
  searchParams,
}: {
  searchParams: Promise<{ id?: string }>;
}) {
  const [data, params] = await Promise.all([loadWorkspace(), searchParams]);
  return <VerifyWorkspace data={data} id={params.id} />;
}
