"use client";
import type { SectionData } from "@/lib/shared/section-data";
import type { Audit, Snapshot } from "@/lib/shared/types";
import {
  auditIngredientId,
  auditTouches,
  auditUndoState,
  ingredientDisplayName,
} from "@/lib/shared/workspace";
import Link from "next/link";
import { RpcButton } from "./mutations";

type ActivityData = Pick<Snapshot, "audit_log"> &
  Partial<Omit<SectionData<"activity">, "audit_log">>;

function target(row: Audit, data: ActivityData) {
  const ingredientId = auditIngredientId(row, data.ingredient_drafts ?? []);
  if (ingredientId)
    return {
      path: "ingredients",
      id: ingredientId,
      name: ingredientDisplayName(
        data.ingredients?.find((i) => i.id === ingredientId)?.inci_name ?? "",
      ),
    };
  const paths: Record<string, string> = {
    product: "products",
    brand: "brands",
    submission: "submissions",
  };
  return {
    path: paths[row.entity_type],
    id: row.entity_id,
    name:
      data.products?.find((p) => p.id === row.entity_id)?.name ??
      data.brands?.find((b) => b.id === row.entity_id)?.name ??
      data.submissions?.find((s) => s.id === row.entity_id)?.product_name,
  };
}
function UndoControl({ row, data }: { row: Audit; data: ActivityData }) {
  const state = auditUndoState(row, data.audit_log);
  if (state === "reversible")
    return (
      <RpcButton name="undo_audit_log_entry" params={{ p_audit_id: row.id }}>
        Undo
      </RpcButton>
    );
  if (state === "undone") return <span className="chip">Undone</span>;
  if (state === "not_reversible")
    return <span className="chip muted">Not auto-reversible</span>;
  return null;
}
export function ActivityTimeline({
  data,
  entityId,
  entityType,
}: {
  data: ActivityData;
  entityId?: string;
  entityType?: string;
}) {
  const rows = data.audit_log.filter(
    (a) =>
      (!entityId || auditTouches(a, entityId, data.ingredient_drafts ?? [])) &&
      (!entityType || a.entity_type === entityType),
  );
  return (
    <ul className="timeline">
      {rows.length === 0 && <li className="muted">No activity yet.</li>}
      {rows.map((row) => {
        const record = target(row, data);
        return (
          <li key={row.id}>
            <div className="row">
              <small>
                {new Date(row.created_at).toLocaleString()} · {row.entity_type}
              </small>
              <UndoControl row={row} data={data} />
            </div>
            <div>
              <strong>{row.action.replaceAll("_", " ")}</strong> ·{" "}
              {record.path ? (
                <Link href={`/${record.path}?id=${record.id}`}>
                  {record.name ?? record.id}
                </Link>
              ) : (
                (record.name ?? row.entity_id)
              )}
            </div>
            <small>Actor: {row.actor ?? "worker"}</small>
            {row.reason && <p>{row.reason}</p>}
            <details>
              <summary>Before → after</summary>
              <pre>
                {JSON.stringify(row.before, null, 2)}
                {"\n→\n"}
                {JSON.stringify(row.after, null, 2)}
              </pre>
            </details>
          </li>
        );
      })}
    </ul>
  );
}
