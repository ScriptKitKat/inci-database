import { countLabel } from "@/lib/curator-changes";
import { BulkActionPanel, BulkCheckbox, BulkSelectAll, BulkSelection } from "@/components/BulkSelection";
import { CuratorNav } from "@/components/CuratorNav";
import { BrandEditor } from "@/components/BrandEditor";
import { ProductHistory } from "@/components/ProductHistory";
import { getCleanupCatalog } from "@/lib/cleanup-data";

export default async function BrandsPage() {
  const { brands, history } = await getCleanupCatalog("brand");
  return <main className="page-shell cleanup-catalog"><h1>Brands</h1><CuratorNav />
    <BulkSelection items={brands.map((entry) => ({ id: entry.id, label: entry.name }))}>
      <BulkActionPanel entity="brand" targets={brands.filter((entry) => !entry.retired).map((entry) => ({ id: entry.id, label: entry.name }))} />
      <label className="bulk-select-all"><BulkSelectAll label="Select all brands" />Select all brands</label>
      {brands.map((entry) => <div className="bulk-row" key={entry.id}><BulkCheckbox id={entry.id} label={entry.name} /><details><summary>{entry.name} · {countLabel(entry.usage, "product")} · {entry.retired ? "Merged" : "Active"}</summary>
        <BrandEditor key={JSON.stringify(entry)} entry={entry} entries={brands} /><ProductHistory entity="brand" history={history.filter((a) => a.entity_id === entry.id)} />
      </details></div>)}
    </BulkSelection>
  </main>;
}
