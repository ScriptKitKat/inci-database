"use client";
import { callRpc } from "@/app/actions";
import { BrandPicker } from "@/components/BrandPicker";
import { FormulaEditor } from "@/components/FormulaEditor";
import { useMutation } from "@/components/mutations";
import type { SectionData } from "@/lib/shared/section-data";
import type { BrandChoice, FormulaItem, Product } from "@/lib/shared/types";
import { formulaPayload } from "@/lib/shared/workspace";
import { useState } from "react";

export function ProductForm({
  data,
  product,
}: {
  data: SectionData<"products">;
  product?: Product;
}) {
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
