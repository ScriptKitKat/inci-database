import { RecentProductActions } from "@/components/RecentProductActions";
import Link from "next/link";
import { CuratorNav } from "@/components/CuratorNav";
import { ProductDetailsEditor } from "@/components/ProductDetailsEditor";
import { ProductHistory } from "@/components/ProductHistory";
import { getProductBrands, getProductHistory, getRecentlyAddedProductDetail } from "@/lib/data";

export default async function RecentProductPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const product = await getRecentlyAddedProductDetail(id);
  const [brands, history] = await Promise.all([getProductBrands(), getProductHistory(id)]);
  return <main className="page-shell detail-page ingredient-review">
    <CuratorNav />
    <Link className="back" href="/products/recent">← Recently added products</Link>
    <p className="eyebrow">Catalog product</p>
    <h1>{product.name}</h1><p className="brand-line">{product.brand}</p>
    <dl className="meta-grid">
      <div><dt>Added</dt><dd>{new Date(product.addedAt).toLocaleString()}</dd></div>
      <div><dt>Source</dt><dd>{product.source}</dd></div>
      <div><dt>Ingredients</dt><dd>{product.ingredientCount}</dd></div>
    </dl>
    {product.shortDescription && <p>{product.shortDescription}</p>}
    {product.submissionId ? <Link href={`/submissions/${product.submissionId}`}>View originating submission</Link> : <p>No originating approved submission is available.</p>}
    <ProductDetailsEditor key={`${product.id}-${product.name}-${product.brandId}-${product.shortDescription}`} product={product} brands={brands} />
    <RecentProductActions key={`${product.id}-${product.published}-${product.ingredients.map((row) => row.ingredientId).join("-")}`} product={product} />
    <ProductHistory history={history} />
  </main>;
}
