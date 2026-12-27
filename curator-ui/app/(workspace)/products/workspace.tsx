"use client";
import type { ProductDetailData } from "@/lib/shared/detail-data";
import { callRpc } from "@/app/actions";
import { ActivityTimeline } from "@/components/ActivityTimeline";
import { DeleteRecord } from "@/components/DeleteRecord";
import { FormulaEditor } from "@/components/FormulaEditor";
import { useMutation } from "@/components/mutations";
import type { Formula, Product } from "@/lib/shared/types";
import { formulaPayload } from "@/lib/shared/workspace";
import Image from "next/image";
import Link from "next/link";
import { useState } from "react";

import { ProductForm } from "./product-form";
function FormulaView({
  formula,
  data,
}: {
  formula: Formula;
  data: ProductDetailData;
}) {
  const [items, setItems] = useState(
    data.product_ingredients
      .filter((pi) => pi.formula_id === formula.id)
      .sort((a, b) => a.position - b.position),
  );
  const mutation = useMutation();
  return (
    <section className="panel">
      <h3>
        Formula version {formula.version} ·{" "}
        {formula.is_current ? "Current" : "Read-only history"}
      </h3>
      <FormulaEditor
        data={data}
        items={items}
        readOnly={!formula.is_current}
        onChange={(next) =>
          setItems(next.map((item) => ({ ...item, formula_id: formula.id })))
        }
      />
      {formula.is_current && (
        <button
          className="primary"
          disabled={mutation.pending}
          onClick={() =>
            mutation.run(() =>
              callRpc("update_formula_ingredients", {
                p_formula_id: formula.id,
                p_items: formulaPayload(items),
              }),
            )
          }
        >
          Save formula
        </button>
      )}
      {mutation.feedback}
    </section>
  );
}
function ProductDetail({
  product,
  data,
}: {
  product: Product;
  data: ProductDetailData;
}) {
  const formulas = data.product_formulas
    .filter((f) => f.product_id === product.id)
    .sort((a, b) => b.version - a.version);
  const [formulaId, setFormulaId] = useState(
    formulas.find((f) => f.is_current)?.id,
  );
  const formula = formulas.find((f) => f.id === formulaId);
  return (
    <>
      <Link href="/products">← All products</Link>
      <h1>{product.name}</h1>
      <div className="grid">
        <section className="panel">
          <h3>Product details</h3>
          <ProductForm product={product} data={data} />
        </section>
        <section className="panel">
          <h3>Product photos</h3>
          <div className="photos">
            {data.product_images
              .filter((p) => p.product_id === product.id)
              .sort((a, b) => a.sort_order - b.sort_order)
              .map((p) => (
                <a href={p.url} key={p.id} target="_blank" rel="noreferrer">
                  <Image
                    unoptimized
                    width={480}
                    height={320}
                    src={p.url ?? ""}
                    alt={`${product.name} product photo`}
                  />
                </a>
              ))}
          </div>
        </section>
      </div>
      <label>
        Formula version
        <select
          aria-label="Formula version"
          value={formulaId}
          onChange={(e) => setFormulaId(e.target.value)}
        >
          {formulas.map((f) => (
            <option key={f.id} value={f.id}>
              Version {f.version}
              {f.is_current ? " · current" : " · read-only"}
            </option>
          ))}
        </select>
      </label>
      {formula && (
        <FormulaView key={formula.id} formula={formula} data={data} />
      )}
      <DeleteRecord
        name="delete_product"
        id={product.id}
        label={product.name}
        listHref="/products"
        note="This permanently deletes the product, its formula versions, and its photos. Linked submissions are kept and unlinked."
      />
      <h2>Activity</h2>
      <ActivityTimeline data={data} entityId={product.id} />
    </>
  );
}
export function ProductsWorkspace({
  data,
  id,
}: {
  data: ProductDetailData;
  id: string;
}) {
  const product = data.products.find((p) => p.id === id);
  if (product)
    return <ProductDetail key={product.id} product={product} data={data} />;
  return null;
}
