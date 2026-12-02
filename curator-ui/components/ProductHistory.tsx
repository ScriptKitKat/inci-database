import type { ProductAudit } from "@/lib/types";

const labels: Record<string, string> = {
  unpublish: "Pulled back", republish: "Republished", revise_ingredients: "Revised ingredients", update_details: "Updated details",
  published: "Published", unpublished_reason: "Pull-back reason", unpublished_at: "Pulled back at",
  ingredient_ids: "Ingredient IDs (in order)", name: "Name", brand_id: "Brand ID", slug: "Slug", short_description: "Short description",
};

function Snapshot({ value }: { value: Record<string, unknown> }) {
  return <dl>{Object.entries(value).map(([key, entry]) => <div key={key}>
    <dt>{labels[key] || key}</dt><dd>{entry === null ? "—" : Array.isArray(entry) ? entry.join(" → ") : typeof entry === "object" ? JSON.stringify(entry) : String(entry)}</dd>
  </div>)}</dl>;
}

export function ProductHistory({ history, entity = "product" }: { history: ProductAudit[]; entity?: "product" | "ingredient" | "function" | "brand" }) {
  return <section><h2>History</h2>{history.length ? <ol>{history.map((audit) => <li key={audit.id}>
    <p><time dateTime={audit.created_at}>{new Date(audit.created_at).toLocaleString()}</time> · {audit.actor} · {labels[audit.action] || audit.action}</p>
    {audit.reason && <p>{audit.reason}</p>}
    <h3>Before</h3><Snapshot value={audit.before} /><h3>After</h3><Snapshot value={audit.after} />
  </li>)}</ol> : <p>No {entity} history yet.</p>}</section>;
}
