import { loadSection, loadDraftDetail } from "@/lib/server/data";
import { DraftsList } from "./list";
import { DraftsWorkspace } from "./workspace";

export default async function Page({
  searchParams,
}: {
  searchParams: Promise<{ id?: string }>;
}) {
  const { id } = await searchParams;
  if (id) return <DraftsWorkspace data={await loadDraftDetail(id)} id={id} />;
  return <DraftsList data={await loadSection("ai-drafts")} />;
}
