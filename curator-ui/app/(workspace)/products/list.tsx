"use client";
import Link from "next/link";
import { useState } from "react";

import type { SectionData } from "@/lib/shared/section-data";
import { ProductForm } from "./product-form";

export function ProductsList({ data }: { data: SectionData<"products"> }) {
  const [query, setQuery] = useState("");
  const [unmatchedOnly, setUnmatchedOnly] = useState(false);
  const unmatchedFormulas = new Set(
    data.product_ingredients
      .filter((pi) => !pi.ingredient_id)
      .map((pi) => pi.formula_id),
  );
  const unmatchedProducts = new Set(
    data.product_formulas
      .filter((f) => f.is_current && unmatchedFormulas.has(f.id))
      .map((f) => f.product_id),
  );
  return (
    <>
      <span className="eyebrow">THE PRODUCT CATALOG</span>
      <h1>Products</h1>
      <details className="panel">
        <summary>+ New Product</summary>
        <ProductForm data={data} />
      </details>
      <div className="toolbar">
        <input
          placeholder="Search name, brand, barcode…"
          aria-label="Search products"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
        />
        <label className="check">
          <input
            type="checkbox"
            checked={unmatchedOnly}
            onChange={(e) => setUnmatchedOnly(e.target.checked)}
          />
          Has unmatched ingredients
        </label>
      </div>
      <table>
        <thead>
          <tr>
            <th>Product</th>
            <th>Brand</th>
            <th>Barcode</th>
            <th>Formula</th>
          </tr>
        </thead>
        <tbody>
          {data.products
            .filter(
              (p) =>
                (!unmatchedOnly || unmatchedProducts.has(p.id)) &&
                [
                  p.name,
                  p.barcode,
                  data.brands.find((b) => b.id === p.brand_id)?.name,
                ]
                  .join(" ")
                  .toLowerCase()
                  .includes(query.toLowerCase()),
            )
            .map((p) => (
              <tr key={p.id}>
                <td>
                  <Link href={`/products?id=${p.id}`}>{p.name}</Link>
                </td>
                <td>{data.brands.find((b) => b.id === p.brand_id)?.name}</td>
                <td>{p.barcode}</td>
                <td>
                  {unmatchedProducts.has(p.id) ? (
                    <span className="chip">Needs linking</span>
                  ) : (
                    "Linked"
                  )}
                </td>
              </tr>
            ))}
        </tbody>
      </table>
    </>
  );
}
