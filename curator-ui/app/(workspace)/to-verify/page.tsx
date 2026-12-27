import { loadSection, loadWorkspace } from "@/lib/server/data";
import { VerifyList } from "./list";
import { VerifyWorkspace } from "./workspace";

export default async function Page({
  searchParams,
}: {
  searchParams: Promise<{ id?: string }>;
}) {
  const { id } = await searchParams;
  if (id) return <VerifyWorkspace data={await loadWorkspace()} id={id} />;
  return <VerifyList data={await loadSection("to-verify")} />;
}
