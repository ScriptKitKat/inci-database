"use client";

import { useEffect, useRef, useState } from "react";

type Ingredient = { id: string; inci_name: string; confidence?: number };

export function IngredientDialog({ label, initialQuery = label, onCancel, onConfirm }: { label: string; initialQuery?: string; onCancel: () => void; onConfirm: (ingredient: Ingredient) => void }) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [query, setQuery] = useState(initialQuery);
  const [results, setResults] = useState<Ingredient[]>([]);
  const [selected, setSelected] = useState<Ingredient | null>(null);
  const [loading, setLoading] = useState(false);
  useEffect(() => { dialog.current?.showModal(); }, []);
  useEffect(() => {
    const trimmed = query.trim();
    if (trimmed.length < 2) {
      setResults([]);
      setSelected(null);
      setLoading(false);
      return;
    }
    const controller = new AbortController();
    setLoading(true);
    const timer = setTimeout(async () => {
      try {
        const response = await fetch(`/api/ingredients?q=${encodeURIComponent(trimmed)}`, {
          cache: "no-store",
          signal: controller.signal,
        });
        if (!response.ok) return setResults([]);
        const matches = (await response.json()) as Ingredient[];
        setResults(matches);
        setSelected(matches.find((ingredient) => ingredient.inci_name.toLocaleLowerCase() === trimmed.toLocaleLowerCase()) || null);
      } catch {
        if (!controller.signal.aborted) setResults([]);
      } finally {
        if (!controller.signal.aborted) setLoading(false);
      }
    }, 200);
    return () => { clearTimeout(timer); controller.abort(); };
  }, [query]);
  const exactExistingMatch = selected?.inci_name.toLocaleLowerCase() === query.trim().toLocaleLowerCase();
  return <dialog ref={dialog} onCancel={onCancel} className="modal"><div className="modal-content"><p className="eyebrow">Match existing ingredient</p><h2>{label}</h2><label>Search existing ingredients<input role="combobox" aria-expanded={results.length > 0} aria-controls="ingredient-matches" value={query} onChange={(e) => { setQuery(e.target.value); setSelected(null); }} autoFocus /></label><div id="ingredient-matches" role="listbox" className="search-results">{results.map((ingredient) => <button type="button" role="option" aria-selected={selected?.id === ingredient.id} key={ingredient.id} className={selected?.id === ingredient.id ? "selected" : ""} onClick={() => { setQuery(ingredient.inci_name); setSelected(ingredient); }}><span>{ingredient.inci_name}</span>{ingredient.confidence !== undefined && <small>{Math.round(ingredient.confidence * 100)}% match</small>}</button>)}</div>{loading && <p>Searching current ingredient database…</p>}{!loading && query.trim().length >= 2 && results.length === 0 && <p>No existing ingredients found.</p>}{selected && exactExistingMatch && <p>Link “{label}” to “{selected.inci_name}”?</p>}<div className="modal-actions">{selected && exactExistingMatch && <button className="primary" onClick={() => onConfirm(selected)}>Confirm match</button>}<button onClick={onCancel}>Cancel</button></div></div></dialog>;
}
