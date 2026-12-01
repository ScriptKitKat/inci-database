"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { updateProductDetailsAction } from "@/app/actions";
import type { Brand, RecentlyAddedProductDetail } from "@/lib/types";

export function ProductDetailsEditor({ product, brands }: { product: RecentlyAddedProductDetail; brands: Brand[] }) {
  const router = useRouter();
  const [editing, setEditing] = useState(false);
  const [name, setName] = useState(product.name);
  const [brandId, setBrandId] = useState(product.brandId);
  const [shortDescription, setShortDescription] = useState(product.shortDescription || "");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");

  async function save(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault(); setBusy(true); setError(""); setMessage("");
    try {
      const result = await updateProductDetailsAction(product.id, { name, brandId, shortDescription });
      if (!result.ok) { setError(result.error || "Could not save product."); return; }
      setEditing(false); setMessage("Product details saved."); router.refresh();
    } catch {
      setError("Could not save product. Try again.");
    } finally { setBusy(false); }
  }

  return <section className="recent-product-actions">
    <h2>Product details</h2>
    {error && <p role="alert">{error}</p>}{message && <p role="status">{message}</p>}
    {!editing ? <button onClick={() => {
      setName(product.name); setBrandId(product.brandId); setShortDescription(product.shortDescription || "");
      setError(""); setMessage(""); setEditing(true);
    }}>Edit product details</button> : <form onSubmit={save}><fieldset disabled={busy}>
      <legend>Edit product details</legend>
      <label>Product name<input required value={name} onChange={(event) => setName(event.target.value)} /></label>
      <label>Brand<select value={brandId} onChange={(event) => setBrandId(event.target.value)}>
        {brands.map((brand) => <option key={brand.id} value={brand.id}>{brand.name}</option>)}
      </select></label>
      <label>Short description<textarea value={shortDescription} onChange={(event) => setShortDescription(event.target.value)} /></label>
      <button type="submit" disabled={!name.trim()}>Save details</button>
      <button type="button" onClick={() => { setEditing(false); setError(""); }}>Cancel details</button>
    </fieldset></form>}
  </section>;
}
