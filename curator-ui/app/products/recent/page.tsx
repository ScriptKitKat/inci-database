import Link from "next/link";
import { CuratorNav } from "@/components/CuratorNav";
import { getRecentlyAddedProducts } from "@/lib/data";

export default async function RecentProductsPage({ searchParams }: { searchParams: Promise<{ page?: string }> }) {
  const { page: requestedPage } = await searchParams;
  const { products, page, hasNextPage } = await getRecentlyAddedProducts(requestedPage);
  return <main className="page-shell">
    <header className="topbar"><div><p className="eyebrow">INCI database</p><h1>Recently added products</h1></div></header>
    <CuratorNav />
    {products.length ? <div className="table-wrap"><table>
      <thead><tr><th>Product</th><th>Brand</th><th>Added</th><th>Ingredients</th><th>Publication</th><th>Source</th><th>Submission</th></tr></thead>
      <tbody>{products.map((product) => <tr key={product.id}>
        <td><Link href={`/products/recent/${product.id}`}>{product.name}</Link></td>
        <td><Link href={`/products/recent/${product.id}`}>{product.brand}</Link></td>
        <td>{new Date(product.addedAt).toLocaleString()}</td><td>{product.ingredientCount}</td><td>{product.published ? "Published" : "Pulled back / not published"}</td><td>{product.source}</td>
        <td>{product.submissionId ? <Link href={`/submissions/${product.submissionId}`}>View submission</Link> : "No submission available"}</td>
      </tr>)}</tbody>
    </table></div> : <section className="empty"><h2>No recently added products on this page.</h2></section>}
    <nav className="filters" aria-label="Product pages">
      {page > 1 && <Link href={`/products/recent?page=${page - 1}`}>Previous page</Link>}
      <span>Page {page}</span>
      {hasNextPage && <Link href={`/products/recent?page=${page + 1}`}>Next page</Link>}
    </nav>
  </main>;
}
