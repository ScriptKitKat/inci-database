import Link from "next/link";
import type { Snapshot } from "@/lib/shared/types";
export function ActivityTimeline({
  data,
  entityId,
  entityType,
}: {
  data: Snapshot;
  entityId?: string;
  entityType?: string;
}) {
  const rows = data.audit_log.filter(
    (a) =>
      (!entityId ||
        a.entity_id === entityId ||
        (a.entity_type === "ingredient_draft" &&
          data.ingredient_drafts.some(
            (d) => d.id === a.entity_id && d.ingredient_id === entityId,
          ))) &&
      (!entityType || a.entity_type === entityType),
  );
  return (
    <ul className="timeline">
      {rows.length === 0 && <li className="muted">No activity yet.</li>}
      {rows.map((row) => {
        const record =
          data.ingredients.find((i) => i.id === row.entity_id)?.inci_name ??
          data.products.find((p) => p.id === row.entity_id)?.name ??
          data.brands.find((b) => b.id === row.entity_id)?.name ??
          data.submissions.find((s) => s.id === row.entity_id)?.product_name ??
          row.entity_id;
        const path = (
          {
            ingredient: "ingredients",
            product: "products",
            brand: "brands",
            submission: "submissions",
          } as Record<string, string>
        )[row.entity_type];
        return (
          <li key={row.id}>
            <small>
              {new Date(row.created_at).toLocaleString()} · {row.entity_type}
            </small>
            <div>
              <strong>{row.action.replaceAll("_", " ")}</strong> ·{" "}
              {path ? (
                <Link href={`/${path}?id=${row.entity_id}`}>{record}</Link>
              ) : (
                record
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
