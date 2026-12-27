import { loadSection } from "@/lib/server/data";
import { ActivityWorkspace } from "./workspace";

export default async function Page() {
  return <ActivityWorkspace data={await loadSection("activity")} />;
}
