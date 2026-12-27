import { loadSection, loadWorkspace } from "@/lib/server/data";
import { DraftsList } from "./list";
import { DraftsWorkspace } from "./workspace";

export default async function Page({
  searchParams,
}: {
  searchParams: Promise<{ id?: string }>;
}) {
  const { id } = await searchParams;
  if (id) return <DraftsWorkspace data={await loadWorkspace()} id={id} />;
  return <DraftsList data={await loadSection("ai-drafts")} />;
}
