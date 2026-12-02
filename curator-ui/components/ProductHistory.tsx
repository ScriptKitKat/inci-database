import { UndoChange } from "@/components/UndoChange";
import { fieldLabel, formatValue } from "@/lib/curator-changes";
import type { HistoryEntry } from "@/lib/types";

function Snapshot({ value }: { value: Record<string, unknown> }) {
  return <dl>{Object.entries(value).map(([key, entry]) => <div key={key}>
    <dt>{fieldLabel(key)}</dt><dd>{formatValue(entry)}</dd>
  </div>)}</dl>;
}

function actionLabel(audit: HistoryEntry, history: HistoryEntry[]) {
  if (audit.action !== "undo") return fieldLabel(audit.action);
  const undone = history.find((entry) => entry.id === audit.undoes_id);
  return undone ? `Undid ${fieldLabel(undone.action).toLowerCase()} from ${new Date(undone.created_at).toLocaleString()}` : "Undid an earlier change";
}

export function ProductHistory({ history, entity = "product" }: { history: HistoryEntry[]; entity?: "product" | "ingredient" | "function" | "brand" }) {
  return <section className="history"><h2>History</h2>{history.length ? <ol>{history.map((audit) => <li key={audit.id}>
    <p><time dateTime={audit.created_at}>{new Date(audit.created_at).toLocaleString()}</time> · {audit.actor} · {actionLabel(audit, history)}</p>
    {audit.reason && <p>{audit.reason}</p>}
    <h3>Before</h3><Snapshot value={audit.before} /><h3>After</h3><Snapshot value={audit.after} />
    <UndoChange key={JSON.stringify(audit.undo)} plan={audit.undo} />
  </li>)}</ol> : <p>No {entity} history yet.</p>}</section>;
}
