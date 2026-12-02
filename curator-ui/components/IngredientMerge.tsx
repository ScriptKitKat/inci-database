"use client";

import { useState } from "react";
import { searchMergeIngredientsAction } from "@/app/cleanup-actions";
import { CleanupForm } from "@/components/CleanupForm";

export function IngredientMerge({ source }: { source: string }) {
  const [q, setQ] = useState("");
  const [results, setResults] = useState<{ id: string; inci_name: string }[]>([]);
  const [target, setTarget] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  return <section className="cleanup-editor"><h2>Merge ingredient</h2><p>Prefer merging duplicates. Retire only when there is no survivor.</p>
    <form onSubmit={async (event) => {
      event.preventDefault(); setBusy(true); setError(""); setTarget("");
      try { const result = await searchMergeIngredientsAction(source, q); if (result.ok) setResults(result.ingredients); else setError(result.error); }
      catch { setError("Could not search ingredients."); }
      finally { setBusy(false); }
    }}><label>Search for a surviving ingredient<input required minLength={2} value={q} onChange={(event) => { setQ(event.target.value); setTarget(""); setResults([]); }} /></label>
      <button disabled={busy} type="submit">Find survivor</button></form>
    {error && <p role="alert">{error}</p>}
    {results.length > 0 && <label>Surviving ingredient<select value={target} onChange={(event) => setTarget(event.target.value)}><option value="">Choose survivor</option>{results.map((i) => <option key={i.id} value={i.id}>{i.inci_name}</option>)}</select></label>}
    {target && <CleanupForm key={target} request={{ kind: "ingredientMerge", source, target }} />}
  </section>;
}
