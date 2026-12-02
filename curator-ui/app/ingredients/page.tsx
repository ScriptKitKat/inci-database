import Link from "next/link";
import { BulkActionPanel, BulkCheckbox, BulkSelectAll, BulkSelection } from "@/components/BulkSelection";
import { CuratorNav } from "@/components/CuratorNav";
import { getIngredients } from "@/lib/ingredient-workspace-data";

export default async function IngredientsPage({ searchParams }: { searchParams: Promise<{ page?: string; q?: string; state?: string }> }) {
  const requested = await searchParams;
  const { ingredients, page, q, state, hasNextPage } = await getIngredients(requested.page, requested.q, requested.state);
  const pageLink = (value: number) => `/ingredients?${new URLSearchParams({ page: String(value), q, state })}`;
  return <main className="page-shell">
    <header className="topbar"><div><p className="eyebrow">INCI database</p><h1>Ingredients</h1></div></header><CuratorNav />
    <form className="filters" action="/ingredients">
      <label>Search INCI name<input type="search" name="q" defaultValue={q} /></label>
      <label>State<select name="state" defaultValue={state}><option value="all">All</option><option value="active">Active</option><option value="retired">Retired</option></select></label>
      <button type="submit">Search</button>
    </form>
    {ingredients.length ? <BulkSelection key={pageLink(page)} items={ingredients.map((row) => ({ id: row.id, label: row.inci_name }))}>
      <BulkActionPanel entity="ingredient" />
      <div className="table-wrap"><table>
        <thead><tr><th className="select-cell"><BulkSelectAll label="Select all ingredients on this page" /></th><th>Ingredient</th><th>Rating</th><th>State</th><th>Used in products</th></tr></thead>
        <tbody>{ingredients.map((row) => <tr key={row.id}><td className="select-cell"><BulkCheckbox id={row.id} label={row.inci_name} /></td><td><Link href={`/ingredients/${row.id}`}>{row.inci_name}</Link></td>
          <td>{row.ingredient_information?.rating || "—"}</td><td>{row.retired ? "Retired" : "Active"}</td><td>{row.product_ingredients[0]?.count || 0}</td></tr>)}</tbody>
      </table></div>
    </BulkSelection> : <section className="empty"><h2>No ingredients match.</h2></section>}
    <nav className="filters" aria-label="Ingredient pages">{page > 1 && <Link href={pageLink(page - 1)}>Previous page</Link>}<span>Page {page}</span>{hasNextPage && <Link href={pageLink(page + 1)}>Next page</Link>}</nav>
  </main>;
}
