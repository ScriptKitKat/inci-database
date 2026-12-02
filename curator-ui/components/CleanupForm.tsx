"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { applyCleanupAction, previewCleanupAction } from "@/app/cleanup-actions";
import { validCuratorReason, type CleanupPreview, type CleanupRequest } from "@/lib/curator-cleanup";

export function CleanupForm({ request }: { request: CleanupRequest }) {
  const router = useRouter();
  const [preview, setPreview] = useState<CleanupPreview | null>(null);
  const [reason, setReason] = useState("");
  const [confirmed, setConfirmed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");
  async function run(apply: boolean) {
    setBusy(true); setError(""); setMessage("");
    try {
      if (!apply) {
        setPreview(null); setConfirmed(false);
        const result = await previewCleanupAction(request);
        if (result.ok) setPreview(result.preview); else setError(result.error);
      } else {
        const result = await applyCleanupAction(request, reason, confirmed, preview);
        if (!result.ok) { setError(result.error || "Could not apply change."); setPreview(null); setConfirmed(false); return; }
        setPreview(null); setConfirmed(false); setReason(""); setMessage("Change saved.");
        if (request.kind === "ingredientMerge") router.push(`/ingredients/${request.target}`);
        router.refresh();
      }
    } catch { setError("Could not complete change. Try again."); }
    finally { setBusy(false); }
  }
  return <div className="form-stack cleanup-editor"><fieldset disabled={busy}>
    <legend>Preview and confirm</legend><button type="button" onClick={() => run(false)}>Preview change</button>
    {error && <p role="alert">{error}</p>}{message && <p role="status">{message}</p>}
    {preview && <section aria-label="Change preview">
      {preview.errors.map((entry) => <p role="alert" key={entry}>{entry}</p>)}
      {preview.usage_count !== undefined && <p>{preview.usage_count} ingredients use this function. Prefer merge for a used function. Retiring preserves existing assignments and prevents new assignments.</p>}
      {preview.product_lines && <><h3>Product lines</h3>{preview.product_lines.length ? <ul>{preview.product_lines.map((line, index) => <li key={index}>{line.product_name} · position {line.source_line.position} · {line.target_lines.length ? "Collapse with target; keep earliest position" : "Retarget to survivor"}</li>)}</ul> : <p>No product lines to move.</p>}</>}
      {preview.source_name_alias && <p>Keep {preview.source_name_alias} as an alias on the survivor.</p>}
      {preview.aliases && <ul>{preview.aliases.map((alias) => <li key={`${alias.alias}:${alias.language}`}>{alias.alias} ({alias.language}): {alias.resolution}</li>)}</ul>}
      {preview.alias_conflicts && <ul>{preview.alias_conflicts.map((conflict, index) => <li key={index}>Alias {conflict.alias} also matches {conflict.other_ingredient}.</li>)}</ul>}
      {preview.fields && <><h3>Content</h3><ul>{preview.fields.map((field) => <li key={`${field.section}:${field.field}`}>{field.section} · {field.field}: {field.resolution}<div>Source: {JSON.stringify(field.source)}</div><div>Target: {JSON.stringify(field.target)}</div></li>)}</ul></>}
      {preview.conflicts && <><p>Products will move to the target brand. Product names and URLs stay as they are.</p><ul>{preview.conflicts.map((conflict, index) => <li key={index}>Conflicting product: {conflict.name}</li>)}</ul></>}
      <label>Reason (at least 10 characters)<textarea value={reason} onChange={(event) => { setReason(event.target.value); setConfirmed(false); }} /></label>
      <label className="confirm-change"><input type="checkbox" checked={confirmed} onChange={(event) => setConfirmed(event.target.checked)} />Confirm this change</label>
      <button type="button" disabled={preview.errors.length > 0 || !confirmed || !validCuratorReason(reason)} onClick={() => run(true)}>Apply change</button>
    </section>}
  </fieldset></div>;
}
