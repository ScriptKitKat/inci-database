"use client";

import Link from "next/link";
import { useState } from "react";
import { useRouter } from "next/navigation";
import { republishProductAction, reviseProductIngredientsAction, unpublishProductAction } from "@/app/actions";
import type { RecentlyAddedProductDetail } from "@/lib/types";
import { IngredientDialog } from "./IngredientDialog";

export function RecentProductActions({ product }: { product: RecentlyAddedProductDetail }) {
  const router = useRouter();
  const [published, setPublished] = useState(product.published);
  const [editing, setEditing] = useState(false);
  const [rows, setRows] = useState(product.ingredients);
  const [swapIndex, setSwapIndex] = useState<number | null>(null);
  const [reason, setReason] = useState("");
  const [confirmed, setConfirmed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const [error, setError] = useState("");

  function move(index: number, offset: number) {
    const next = [...rows];
    [next[index], next[index + offset]] = [next[index + offset], next[index]];
    setRows(next);
  }

  async function save(kind: "hide" | "revise" | "republish") {
    setBusy(true); setError(""); setMessage("");
    try {
      const result = kind === "hide"
        ? await unpublishProductAction(product.id, reason)
        : kind === "republish" ? await republishProductAction(product.id, reason)
        : await reviseProductIngredientsAction(product.id, rows.map((row) => row.ingredientId));
      if (!result.ok) { setError(result.error || "Could not save product."); return; }
      if (kind !== "revise") { setPublished(kind === "republish"); setReason(""); setConfirmed(false); }
      else setEditing(false);
      setMessage(kind === "republish" ? "Product republished in the app." : kind === "hide" ? "Product pulled back and hidden from the app." : "Ingredients saved.");
      router.refresh();
    } catch {
      setError("Could not save product. Try again.");
    } finally {
      setBusy(false);
    }
  }

  return <div className="recent-product-actions"><section>
    <p>{published ? "Published in the app" : "Pulled back / not published · Hidden from the app"}</p>
    {error && <p role="alert">{error}</p>}
    {message && <p role="status">{message}</p>}
    <h2>Stored ingredients</h2>
    {!editing ? <><button onClick={() => { setRows(product.ingredients); setEditing(true); }} disabled={busy}>Fix ingredients</button>
      {product.ingredients.length ? <div className="table-wrap"><table>
        <thead><tr><th>#</th><th>Ingredient</th><th>Rating</th><th>Functions</th></tr></thead>
        <tbody>{product.ingredients.map((ingredient) => <tr key={ingredient.id}>
          <td>{ingredient.position}</td><td><Link href={`/ingredients/${ingredient.ingredientId}`}>{ingredient.name}</Link></td><td>{ingredient.rating || "—"}</td><td>{ingredient.functions?.join(", ") || "—"}</td>
        </tr>)}</tbody>
      </table></div> : <p>No stored ingredients available.</p>}
    </> : <fieldset disabled={busy}>
      <legend>Fix ingredients</legend>
      <ol>{rows.map((row, index) => <li key={row.id}>
        <span>{row.name}</span>
        <button aria-label={`Move ${row.name} up`} disabled={index === 0} onClick={() => move(index, -1)}>Up</button>
        <button aria-label={`Move ${row.name} down`} disabled={index === rows.length - 1} onClick={() => move(index, 1)}>Down</button>
        <button aria-label={`Swap ${row.name}`} onClick={() => setSwapIndex(index)}>Swap</button>
        <button aria-label={`Remove ${row.name}`} disabled={rows.length === 1} onClick={() => setRows(rows.filter((_, i) => i !== index))}>Remove</button>
      </li>)}</ol>
      <button disabled={!rows.length} onClick={() => save("revise")}>Save ingredients</button>
      <button onClick={() => setEditing(false)}>Cancel editing</button>
    </fieldset>}
    {swapIndex !== null && <IngredientDialog label={rows[swapIndex].name} onCancel={() => setSwapIndex(null)} onConfirm={(ingredient) => {
      setRows(rows.map((row, i) => i === swapIndex ? { ...row, ingredientId: ingredient.id, name: ingredient.inci_name } : row));
      setSwapIndex(null);
    }} />}
    </section>
    <section><h2>Original submitted label</h2>
      <p>{product.rawIngredientText?.trim() ? product.rawIngredientText : "No submitted ingredient label text is available."}</p>
    </section>
    <section><fieldset disabled={busy}>
      <legend>{published ? "Pull back product" : "Republish product"}</legend>
      <label>{published ? "Pull-back" : "Republish"} reason (at least 10 characters)<textarea value={reason} onChange={(event) => { setReason(event.target.value); setConfirmed(false); }} /></label>
      <label className="confirm-hide"><input type="checkbox" checked={confirmed} onChange={(event) => setConfirmed(event.target.checked)} />{published ? "Confirm hiding this product from the app" : "Confirm publishing this product in the app"}</label>
      <button className="danger" disabled={!confirmed || reason.trim().length < 10} onClick={() => save(published ? "hide" : "republish")}>{published ? "Pull back" : "Republish"}</button>
    </fieldset></section>
  </div>;
}
