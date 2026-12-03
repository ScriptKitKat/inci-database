"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { undoChangeAction } from "@/app/undo-actions";
import { validCuratorReason } from "@/lib/curator-cleanup";
import { fieldLabel, formatValue } from "@/lib/curator-changes";
import type { UndoPlan } from "@/lib/types";

export function UndoChange({ plan }: { plan: UndoPlan }) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [reason, setReason] = useState("");
  const [confirmed, setConfirmed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  if (!plan.ok) return <div className="undo-change"><button type="button" className="small" disabled aria-describedby={`undo-${plan.audit_id}`}>Undo</button><p id={`undo-${plan.audit_id}`} className="undo-blocked">{plan.error}</p></div>;
  if (!open) return <div className="undo-change"><button type="button" className="small" onClick={() => setOpen(true)}>Undo…</button></div>;
  async function undo() {
    setBusy(true); setError("");
    try {
      const result = await undoChangeAction(plan.audit_id, reason, confirmed);
      if (!result.ok) { setError(result.error || "Could not undo this change."); setConfirmed(false); return; }
      setOpen(false); router.refresh();
    } catch { setError("Could not undo this change. Try again."); }
    finally { setBusy(false); }
  }
  return <div className="undo-change"><fieldset disabled={busy}><legend>Undo this change</legend>
    <section aria-label="Undo preview"><h4>What will change</h4>
      {plan.changes.length ? <dl className="undo-lines">{plan.changes.map((line) => <div key={line.field}><dt>{fieldLabel(line.field)}</dt><dd>Now: {formatValue(line.current)}</dd><dd>After undo: {formatValue(line.restored)}</dd></div>)}</dl> : <p>No field values differ; only the history will record the undo.</p>}
    </section>
    {error && <p role="alert">{error}</p>}
    <label>Undo reason (at least 10 characters)<textarea value={reason} onChange={(event) => { setReason(event.target.value); setConfirmed(false); }} /></label>
    <label className="confirm-change"><input type="checkbox" checked={confirmed} onChange={(event) => setConfirmed(event.target.checked)} />Confirm undo</label>
    <div className="undo-actions"><button type="button" className="primary" disabled={!confirmed || !validCuratorReason(reason)} onClick={undo}>Undo change</button><button type="button" onClick={() => { setOpen(false); setReason(""); setConfirmed(false); setError(""); }}>Cancel</button></div>
  </fieldset></div>;
}
