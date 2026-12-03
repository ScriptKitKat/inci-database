import { countLabel } from "@/lib/curator-changes";
import { BulkActionPanel, BulkCheckbox, BulkSelectAll, BulkSelection } from "@/components/BulkSelection";
import { CuratorNav } from "@/components/CuratorNav";
import { FunctionEditor } from "@/components/FunctionEditor";
import { ProductHistory } from "@/components/ProductHistory";
import { getCleanupCatalog } from "@/lib/cleanup-data";

export default async function FunctionsPage() {
  const { functions, history } = await getCleanupCatalog("ingredient_function");
  return <main className="page-shell cleanup-catalog"><h1>Functions</h1><CuratorNav />
    <BulkSelection items={functions.map((entry) => ({ id: entry.id, label: entry.slug }))}>
      <BulkActionPanel entity="ingredient_function" targets={functions.filter((entry) => !entry.retired).map((entry) => ({ id: entry.id, label: entry.slug }))} />
      <label className="bulk-select-all"><BulkSelectAll label="Select all functions" />Select all functions</label>
      {functions.map((entry) => <div className="bulk-row" key={entry.id}><BulkCheckbox id={entry.id} label={entry.slug} /><details><summary>{entry.slug} · {countLabel(entry.usage, "ingredient")} · {entry.retired ? "Retired" : "Active"}</summary>
        <FunctionEditor key={JSON.stringify(entry)} entry={entry} entries={functions} /><ProductHistory entity="function" history={history.filter((a) => a.entity_id === entry.id)} />
      </details></div>)}
    </BulkSelection>
  </main>;
}
