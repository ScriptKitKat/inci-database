"use client";
import Link from "next/link";
import Image from "next/image";
import { useState } from "react";
import { callRpc } from "@/app/actions";
import type {
  BrandChoice,
  Formula,
  FormulaItem,
  Product,
  Snapshot,
} from "@/lib/shared/types";
import { formulaPayload } from "@/lib/shared/workspace";
import { ActivityTimeline } from "@/components/ActivityTimeline";
import { DeleteRecord } from "@/components/DeleteRecord";
import { BrandPicker } from "@/components/BrandPicker";
import { FormulaEditor } from "@/components/FormulaEditor";
import { useMutation } from "@/components/mutations";

function ProductForm({ data, product }: { data: Snapshot; product?: Product }) {
  const [brand, setBrand] = useState<BrandChoice | null>(
    product ? { id: product.brand_id } : null,
  );
  const [name, setName] = useState(product?.name ?? "");
  const [barcode, setBarcode] = useState(product?.barcode ?? "");
  const [items, setItems] = useState<FormulaItem[]>([
    { position: 0, raw_text: "", ingredient_id: null, is_optional: false },
  ]);
  const mutation = useMutation();
  return (
    <form
      className="stack"
      onSubmit={(e) => {
        e.preventDefault();
        mutation.run(async () => {
          if (!brand) return { error: "Choose a brand" };
          let brandId = brand.id;
          if (brand.name) {
            const created = await callRpc("create_brand", {
              p_name: brand.name,
            });
            if (created.error) return created;
            brandId = String(created.data);
          }
          return callRpc(product ? "update_product" : "create_product_manual", {
            ...(product
              ? { p_id: product.id }
              : { p_items: formulaPayload(items) }),
            p_brand_id: brandId,
            p_name: name,
            p_barcode: barcode || null,
          });
        });
      }}
    >
      <label>
        Brand
        <BrandPicker
          brands={data.brands}
          value={brand}
          onChange={setBrand}
          createdOn="save"
        />
      </label>
      <label>
        Product name
        <input
          name="name"
          required
          value={name}
          onChange={(event) => setName(event.target.value)}
        />
      </label>
      <label>
        Barcode
        <input
          name="barcode"
          value={barcode}
          onChange={(event) => setBarcode(event.target.value)}
        />
      </label>
      {!product && (
        <FormulaEditor data={data} items={items} onChange={setItems} />
      )}
      <button disabled={mutation.pending || !brand} className="primary">
        {product ? "Save product" : "Create product"}
      </button>
      {mutation.feedback}
    </form>
  );
}
function FormulaView({ formula, data }: { formula: Formula; data: Snapshot }) {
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
  data: Snapshot;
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
  data: Snapshot;
  id?: string;
}) {
  const [query, setQuery] = useState("");
  const [unmatchedOnly, setUnmatchedOnly] = useState(false);
  const product = data.products.find((p) => p.id === id);
  if (product)
    return <ProductDetail key={product.id} product={product} data={data} />;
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
