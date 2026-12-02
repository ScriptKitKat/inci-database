import Link from "next/link";

export function CuratorNav() {
  return <nav className="filters" aria-label="Curator navigation">
    <Link href="/">Review queue</Link>
    <Link href="/ingredients">Ingredients</Link>
    <Link href="/functions">Functions</Link>
    <Link href="/brands">Brands</Link>
    <Link href="/products">Products</Link>
    <Link href="/products/recent">Recently added</Link>
  </nav>;
}
