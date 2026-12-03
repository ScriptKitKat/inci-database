"use client";

import { countLabel } from "@/lib/curator-changes";
import { useState } from "react";
import { useRouter } from "next/navigation";
import { updateBrandAction } from "@/app/cleanup-actions";
import { CleanupForm } from "@/components/CleanupForm";
import { validCuratorReason, type CatalogBrand } from "@/lib/curator-cleanup";

export function BrandEditor({ entry, entries }: { entry: CatalogBrand; entries: CatalogBrand[] }) {
  const router = useRouter();
  const [name, setName] = useState(entry.name);
  const [slug, setSlug] = useState(entry.slug);
  const [reason, setReason] = useState("");
  const [confirmed, setConfirmed] = useState(false);
  const [target, setTarget] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  return <section className="cleanup-editor"><h2>{entry.name}</h2><p>{countLabel(entry.usage, "product")} · {entry.retired ? "Merged" : "Active"}{entry.merged_into_id && ` into ${entries.find((b) => b.id === entry.merged_into_id)?.name || entry.merged_into_id}`}</p>
    {!entry.retired && <><form onSubmit={async (event) => {
      event.preventDefault(); setBusy(true); setError("");
      try { const result = await updateBrandAction(entry.id, name, slug, reason, confirmed); if (!result.ok) setError(result.error || "Could not save brand."); else { setConfirmed(false); setReason(""); router.refresh(); } }
      catch { setError("Could not save brand."); } finally { setBusy(false); }
    }}><fieldset disabled={busy}><legend>Edit brand</legend>
      {error && <p role="alert">{error}</p>}
      <label>Brand name<input required value={name} onChange={(event) => { setName(event.target.value); setConfirmed(false); }} /></label>
      <label>Brand slug<input required value={slug} onChange={(event) => { setSlug(event.target.value); setConfirmed(false); }} /></label>
      <label>Edit reason (at least 10 characters)<textarea value={reason} onChange={(event) => { setReason(event.target.value); setConfirmed(false); }} /></label>
      <label className="confirm-change"><input type="checkbox" checked={confirmed} onChange={(event) => setConfirmed(event.target.checked)} />Confirm brand edit</label>
      <button type="submit" disabled={!confirmed || !validCuratorReason(reason)}>Save brand</button>
    </fieldset></form>
      <h3>Merge brand</h3><label>Surviving brand<select value={target} onChange={(event) => setTarget(event.target.value)}><option value="">Choose survivor</option>{entries.filter((b) => !b.retired && b.id !== entry.id).map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</select></label>
      {target && <CleanupForm key={target} request={{ kind: "brandMerge", source: entry.id, target }} />}
    </>}
  </section>;
}
