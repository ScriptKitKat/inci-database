import Link from "next/link";
import { CuratorNav } from "@/components/CuratorNav";
import { getRecentlyAddedProductDetail } from "@/lib/data";

export default async function RecentProductPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const product = await getRecentlyAddedProductDetail(id);
  return <main className="page-shell detail-page ingredient-review">
    <CuratorNav />
    <Link className="back" href="/products/recent">← Recently added products</Link>
    <p className="eyebrow">Catalog product · Read-only</p>
    <h1>{product.name}</h1><p className="brand-line">{product.brand}</p>
    <dl className="meta-grid">
      <div><dt>Added</dt><dd>{new Date(product.addedAt).toLocaleString()}</dd></div>
      <div><dt>Source</dt><dd>{product.source}</dd></div>
      <div><dt>Ingredients</dt><dd>{product.ingredientCount}</dd></div>
    </dl>
    {product.shortDescription && <p>{product.shortDescription}</p>}
    {product.submissionId ? <Link href={`/submissions/${product.submissionId}`}>View originating submission</Link> : <p>No originating approved submission is available.</p>}
    <section><h2>Stored ingredients</h2>
      {product.ingredients.length ? <div className="table-wrap"><table>
        <thead><tr><th>#</th><th>Ingredient</th><th>Rating</th><th>Functions</th></tr></thead>
        <tbody>{product.ingredients.map((ingredient) => <tr key={ingredient.id}>
          <td>{ingredient.position}</td><td>{ingredient.name}</td><td>{ingredient.rating || "—"}</td><td>{ingredient.functions?.join(", ") || "—"}</td>
        </tr>)}</tbody>
      </table></div> : <p>No stored ingredients available.</p>}
    </section>
    <section><h2>Original submitted label</h2>
      <p>{product.rawIngredientText?.trim() ? product.rawIngredientText : "No submitted ingredient label text is available."}</p>
    </section>
  </main>;
}
