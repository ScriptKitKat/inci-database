import { CuratorNav } from "@/components/CuratorNav";
import { BrandEditor } from "@/components/BrandEditor";
import { ProductHistory } from "@/components/ProductHistory";
import { getCleanupCatalog } from "@/lib/cleanup-data";

export default async function BrandsPage() {
  const { brands, history } = await getCleanupCatalog("brand");
  return <main className="page-shell cleanup-catalog"><h1>Brands</h1><CuratorNav />
    {brands.map((entry) => <details key={entry.id}><summary>{entry.name} · {entry.usage} products · {entry.retired ? "Merged" : "Active"}</summary>
      <BrandEditor key={JSON.stringify(entry)} entry={entry} entries={brands} /><ProductHistory entity="brand" history={history.filter((a) => a.entity_id === entry.id)} />
    </details>)}
  </main>;
}
