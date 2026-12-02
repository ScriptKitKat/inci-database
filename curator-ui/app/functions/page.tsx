import { CuratorNav } from "@/components/CuratorNav";
import { FunctionEditor } from "@/components/FunctionEditor";
import { ProductHistory } from "@/components/ProductHistory";
import { getCleanupCatalog } from "@/lib/cleanup-data";

export default async function FunctionsPage() {
  const { functions, history } = await getCleanupCatalog("ingredient_function");
  return <main className="page-shell cleanup-catalog"><h1>Functions</h1><CuratorNav />
    {functions.map((entry) => <details key={entry.id}><summary>{entry.slug} · {entry.usage} ingredients · {entry.retired ? "Retired" : "Active"}</summary>
      <FunctionEditor key={JSON.stringify(entry)} entry={entry} entries={functions} /><ProductHistory entity="function" history={history.filter((a) => a.entity_id === entry.id)} />
    </details>)}
  </main>;
}
