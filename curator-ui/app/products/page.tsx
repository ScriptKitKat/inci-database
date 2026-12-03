import Link from "next/link";
import { BulkActionPanel, BulkCheckbox, BulkSelectAll, BulkSelection } from "@/components/BulkSelection";
import { CuratorNav } from "@/components/CuratorNav";
import { getProducts } from "@/lib/data";

export default async function ProductsPage({ searchParams }: { searchParams: Promise<{ page?: string; q?: string; publication?: string }> }) {
  const requested = await searchParams;
  const { products, page, q, publication, hasNextPage } = await getProducts(requested.page, requested.q, requested.publication);
  const pageLink = (value: number) => `/products?${new URLSearchParams({ page: String(value), q, publication })}`;
  return <main className="page-shell">
    <header className="topbar"><div><p className="eyebrow">INCI database</p><h1>Products</h1></div></header>
    <CuratorNav />
    <form className="filters" action="/products">
      <label>Search products or brands<input type="search" name="q" defaultValue={q} /></label>
      <label>Publication<select name="publication" defaultValue={publication}>
        <option value="all">All</option><option value="published">Published</option><option value="pulled-back">Pulled back</option>
      </select></label>
      <button type="submit">Search</button>
    </form>
    {products.length ? <BulkSelection key={pageLink(page)} items={products.map((product) => ({ id: product.id, label: product.name }))}>
      <BulkActionPanel entity="product" />
      <div className="table-wrap"><table>
        <thead><tr><th className="select-cell"><BulkSelectAll label="Select all products on this page" /></th><th>Product</th><th>Brand</th><th>Added</th><th>Publication</th></tr></thead>
        <tbody>{products.map((product) => <tr key={product.id}>
          <td className="select-cell"><BulkCheckbox id={product.id} label={product.name} /></td>
          <td><Link href={`/products/recent/${product.id}`}>{product.name}</Link></td><td>{product.brand}</td>
          <td>{new Date(product.addedAt).toLocaleString()}</td><td>{product.published ? "Published" : "Pulled back / not published"}</td>
        </tr>)}</tbody>
      </table></div>
    </BulkSelection> : <section className="empty"><h2>No products match.</h2></section>}
    <nav className="filters" aria-label="Product pages">
      {page > 1 && <Link href={pageLink(page - 1)}>Previous page</Link>}<span>Page {page}</span>
      {hasNextPage && <Link href={pageLink(page + 1)}>Next page</Link>}
    </nav>
  </main>;
}
