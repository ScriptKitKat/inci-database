"use client";

import { countLabel } from "@/lib/curator-changes";
import { useState } from "react";
import { CleanupForm } from "@/components/CleanupForm";
import type { CatalogFunction, CleanupRequest } from "@/lib/curator-cleanup";

export function FunctionEditor({ entry, entries }: { entry: CatalogFunction; entries: CatalogFunction[] }) {
  const [operation, setOperation] = useState<Extract<CleanupRequest, { kind: "function" }>["operation"]>(entry.retired ? "restore" : "rename");
  const [target, setTarget] = useState("");
  return <section className="cleanup-editor"><h2>{entry.slug}</h2><p>{countLabel(entry.usage, "ingredient")} · {entry.retired ? "Retired" : "Active"}{entry.merged_into_slug && ` · Merged into ${entry.merged_into_slug}`}</p>
    {!entry.merged_into_slug && <><label>Function action<select value={operation} onChange={(event) => { setOperation(event.target.value as typeof operation); setTarget(""); }}>
      {entry.retired ? <option value="restore">Restore</option> : <><option value="rename">Rename</option><option value="merge">Merge</option><option value="retire">Retire</option></>}
    </select></label>
      {operation === "rename" && <label>New function slug<input value={target} pattern="[a-z][a-z0-9_]*" maxLength={64} onChange={(event) => setTarget(event.target.value)} /></label>}
      {operation === "merge" && <label>Surviving function<select value={target} onChange={(event) => setTarget(event.target.value)}><option value="">Choose survivor</option>{entries.filter((f) => !f.retired && f.id !== entry.id).map((f) => <option key={f.id} value={f.slug}>{f.slug}</option>)}</select></label>}
      <CleanupForm key={`${operation}:${target}`} request={{ kind: "function", operation, source: entry.slug, target }} />
    </>}
  </section>;
}
