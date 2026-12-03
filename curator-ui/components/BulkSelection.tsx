"use client";

import { createContext, useContext, useState, type ReactNode } from "react";
import { useRouter } from "next/navigation";
import { applyBulkAction, previewBulkAction } from "@/app/bulk-actions";
import { validCuratorReason } from "@/lib/curator-cleanup";
import { bulkOperations, countLabel, maxBulkSelection, type BulkEntity, type BulkItem, type BulkOperation, type BulkPreview, type BulkRequest, type BulkTarget } from "@/lib/curator-changes";

type Selection = { selected: string[]; labels: Map<string, string>; setSelected: (ids: string[], on: boolean) => void };
const SelectionContext = createContext<Selection | null>(null);

function useSelection() {
  const selection = useContext(SelectionContext);
  if (!selection) throw new Error("Bulk selection controls must be inside BulkSelection");
  return selection;
}

export function BulkSelection({ items, children }: { items: BulkTarget[]; children: ReactNode }) {
  const [selected, setSelectedIds] = useState<string[]>([]);
  const labels = new Map(items.map((item) => [item.id, item.label]));
  function setSelected(ids: string[], on: boolean) {
    setSelectedIds((current) => on ? [...current, ...ids.filter((id) => !current.includes(id))] : current.filter((id) => !ids.includes(id)));
  }
  return <SelectionContext.Provider value={{ selected, labels, setSelected }}>{children}</SelectionContext.Provider>;
}

export function BulkCheckbox({ id, label }: { id: string; label: string }) {
  const { selected, setSelected } = useSelection();
  return <input type="checkbox" className="bulk-checkbox" aria-label={`Select ${label}`} checked={selected.includes(id)} onChange={(event) => setSelected([id], event.target.checked)} />;
}

export function BulkSelectAll({ label }: { label: string }) {
  const { selected, labels, setSelected } = useSelection();
  const ids = [...labels.keys()];
  const all = ids.length > 0 && ids.every((id) => selected.includes(id));
  return <input type="checkbox" className="bulk-checkbox" aria-label={label} checked={all} disabled={!ids.length} onChange={(event) => setSelected(ids, event.target.checked)} />;
}

function operationLabel(entity: BulkEntity, operation: BulkOperation) {
  return bulkOperations[entity].find((entry) => entry.value === operation)?.label || operation;
}

function affectedLabel(entity: BulkEntity, operation: BulkOperation, affected: number | null) {
  if (affected === null) return "";
  if (entity === "brand") return ` · moves ${countLabel(affected, "product")}`;
  if (entity === "ingredient_function") return ` · used by ${countLabel(affected, "ingredient")}`;
  if (entity === "ingredient" && operation === "retire") return ` · used in ${countLabel(affected, "product")}`;
  return "";
}

function ItemList({ items, entity, operation }: { items: BulkItem[]; entity: BulkEntity; operation: BulkOperation }) {
  return <ul>{items.map((item) => <li key={item.id}>{item.label}{item.ok ? affectedLabel(entity, operation, item.affected) : `: ${item.error}`}</li>)}</ul>;
}

export function BulkActionPanel({ entity, targets = [] }: { entity: BulkEntity; targets?: BulkTarget[] }) {
  const router = useRouter();
  const { selected, labels, setSelected } = useSelection();
  const [operation, setOperation] = useState<BulkOperation>(bulkOperations[entity][0].value);
  const [target, setTarget] = useState("");
  const [reason, setReason] = useState("");
  const [preview, setPreview] = useState<{ key: string; data: BulkPreview } | null>(null);
  const [confirmed, setConfirmed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [result, setResult] = useState<BulkItem[] | null>(null);
  const merge = operation === "merge";
  const request: BulkRequest = { entity, operation, ids: selected, target: merge ? target || null : null };
  const key = JSON.stringify([request, reason.trim()]);
  const current = preview?.key === key ? preview.data : null;
  const passing = current?.items.filter((item) => item.ok) || [];
  const failing = current?.items.filter((item) => !item.ok) || [];
  const ready = selected.length > 0 && selected.length <= maxBulkSelection && validCuratorReason(reason) && (!merge || Boolean(target));

  async function runPreview() {
    setBusy(true); setError(""); setResult(null); setConfirmed(false);
    try {
      const response = await previewBulkAction(request, reason);
      if (response.ok) setPreview({ key, data: response.preview }); else setError(response.error);
    } catch { setError("Could not preview the bulk change. Try again."); }
    finally { setBusy(false); }
  }
  async function apply() {
    if (!current) return;
    setBusy(true); setError("");
    try {
      const response = await applyBulkAction(request, reason, confirmed, current.expected);
      if (!response.ok) { setError(response.error); return; }
      setResult(response.items); setPreview(null); setConfirmed(false);
      setSelected(response.items.filter((item) => item.ok).map((item) => item.id), false);
      router.refresh();
    } catch { setError("Could not apply the bulk change. Try again."); }
    finally { setBusy(false); }
  }

  if (!selected.length && !result) return <section className="bulk-panel" aria-label="Bulk actions"><p className="bulk-summary">0 selected · select rows to apply a bulk action.</p></section>;
  return <section className="bulk-panel" aria-label="Bulk actions"><fieldset disabled={busy}><legend>Bulk action</legend>
    <div className="bulk-summary"><p>{selected.length} selected{selected.length > maxBulkSelection && ` · select at most ${maxBulkSelection}`}</p>
      {selected.length > 0 && <button type="button" className="text-button" onClick={() => setSelected(selected, false)}>Clear selection</button>}</div>
    <div className="bulk-fields">
      <label>Action<select value={operation} onChange={(event) => { setOperation(event.target.value as BulkOperation); setTarget(""); }}>
        {bulkOperations[entity].map((entry) => <option key={entry.value} value={entry.value}>{entry.label}</option>)}
      </select></label>
      {merge && <label>Survivor<select value={target} onChange={(event) => setTarget(event.target.value)}><option value="">Choose survivor</option>
        {targets.map((entry) => <option key={entry.id} value={entry.id}>{entry.label}</option>)}</select></label>}
      <label>Reason (at least 10 characters)<textarea value={reason} onChange={(event) => setReason(event.target.value)} /></label>
    </div>
    <button type="button" disabled={!ready} onClick={runPreview}>Preview bulk change</button>
    {error && <p role="alert">{error}</p>}
    {current && <section aria-label="Bulk preview">
      <p>{operationLabel(entity, operation)}: {passing.length} of {current.items.length} will change{failing.length > 0 && `, ${failing.length} will fail`}.</p>
      {passing.length > 0 && <><h3>Will change</h3><ItemList items={passing} entity={entity} operation={operation} /></>}
      {failing.length > 0 && <><h3>Will fail</h3><ItemList items={failing} entity={entity} operation={operation} /></>}
      <p>Each item gets its own history entry with this reason. Items that change before you apply are skipped.</p>
      <label className="confirm-change"><input type="checkbox" checked={confirmed} onChange={(event) => setConfirmed(event.target.checked)} />Apply to {countLabel(passing.length, "item")}</label>
      <button type="button" className="primary" disabled={!confirmed || passing.length === 0} onClick={apply}>Apply bulk change</button>
    </section>}
    {result && <section aria-label="Bulk result" role="status">
      <p>{result.filter((item) => item.ok).length} changed{result.some((item) => !item.ok) && `, ${result.filter((item) => !item.ok).length} failed`}.</p>
      {result.some((item) => !item.ok) && <><h3>Failed</h3><ul>{result.filter((item) => !item.ok).map((item) => <li key={item.id}>{labels.get(item.id) || item.label}: {item.error}</li>)}</ul></>}
    </section>}
  </fieldset></section>;
}
