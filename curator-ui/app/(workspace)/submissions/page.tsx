import { loadSection, loadWorkspace } from "@/lib/server/data";
import { SubmissionsList } from "./list";
import { SubmissionsWorkspace } from "./workspace";

export default async function Page({
  searchParams,
}: {
  searchParams: Promise<{ id?: string }>;
}) {
  const { id } = await searchParams;
  if (id) return <SubmissionsWorkspace data={await loadWorkspace()} id={id} />;
  return <SubmissionsList data={await loadSection("submissions")} />;
}
