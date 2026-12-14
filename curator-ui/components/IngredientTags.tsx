"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { editIngredientAction, type IngredientEdit } from "@/app/ingredient-workspace-actions";
import type { IngredientTag, IngredientTagCatalogEntry } from "@/lib/types";

const originLabels: Record<IngredientTag["origin"], string> = { import: "EU list import", llm: "LLM proposal", curator: "Curator" };
const emptyDraft = { tag: "", name: "", url: "", reference: "" };

export function IngredientTags({ ingredientId, retired, tags, catalog }: { ingredientId: string; retired: boolean; tags: IngredientTag[]; catalog: IngredientTagCatalogEntry[] }) {
  const router = useRouter();
  const [draft, setDraft] = useState(emptyDraft);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");
  const labels = new Map(catalog.map((entry) => [entry.slug, entry]));
  const selectable = catalog.filter((entry) => entry.active);
  const editing = tags.find((entry) => entry.tag === draft.tag);

  async function save(edit: IngredientEdit, done: string) {
    setBusy(true); setError(""); setMessage("");
    try {
      const result = await editIngredientAction(ingredientId, edit);
      if (!result.ok) { setError(result.error || "Could not save tag."); return; }
      if (edit.kind === "upsertTag") setDraft(emptyDraft);
      setMessage(done); router.refresh();
    } catch { setError("Could not save tag. Try again."); }
    finally { setBusy(false); }
  }
  function label(slug: string) {
    const entry = labels.get(slug);
    return entry ? `${entry.label} (${entry.kind})${entry.active ? "" : " · inactive"}` : slug;
  }

  return <section className="ingredient-tags" aria-labelledby="ingredient-tags-heading"><h2 id="ingredient-tags-heading">Tags</h2>
    {error && <p className="error" role="alert">{error}</p>}{message && <p role="status">{message}</p>}
    {tags.length ? <ul>{tags.map((entry) => { const editable = !retired && labels.get(entry.tag)?.active; return <li key={entry.tag}>
      <strong>{label(entry.tag)}</strong> · {entry.review_status === "published" ? `Published by ${entry.reviewed_by}` : "Draft"} · {originLabels[entry.origin]}
      <br />Source: {entry.source?.name || "None"}
      {entry.source?.url && <> · <a href={entry.source.url} target="_blank" rel="noreferrer">{entry.source.url}</a></>}
      {entry.source?.reference && <> · {entry.source.reference}</>}
      {entry.review_note && <><br />{entry.review_status === "published" ? "Review rationale" : "AI review rejected"}: {entry.review_note}</>}
      <div className="tag-actions">
        {editable && <button type="button" className="small" disabled={busy} onClick={() => setDraft({ tag: entry.tag, name: entry.source?.name || "", url: entry.source?.url || "", reference: entry.source?.reference || "" })}>Edit {entry.tag}</button>}
        {entry.review_status === "draft"
          ? <>{editable && <button type="button" className="small primary" disabled={busy} onClick={() => save({ kind: "publishTag", tag: entry.tag }, "Tag published.")}>Publish {entry.tag}</button>}
            <button type="button" className="small danger" disabled={busy} onClick={() => save({ kind: "removeTag", tag: entry.tag }, "Draft tag removed.")}>Remove draft {entry.tag}</button></>
          : <button type="button" className="small" disabled={busy} onClick={() => save({ kind: "unpublishTag", tag: entry.tag }, "Tag moved back to draft.")}>Unpublish {entry.tag}</button>}
      </div>
    </li>; })}</ul> : <p>No tags yet.</p>}
    {retired ? <p>Retired ingredients cannot be tagged.</p>
      : <form onSubmit={(event) => { event.preventDefault(); save({ kind: "upsertTag", tag: draft.tag, source: { name: draft.name, url: draft.url, reference: draft.reference } }, "Tag draft saved."); }}>
        <fieldset disabled={busy}><legend>{editing ? `Edit ${draft.tag} tag` : "Add tag"}</legend>
          <label>Tag<select value={draft.tag} required onChange={(event) => setDraft({ ...draft, tag: event.target.value })}>
            <option value="">Choose a tag</option>
            {selectable.map((entry) => <option key={entry.slug} value={entry.slug}>{entry.label} ({entry.kind})</option>)}
          </select></label>
          <label>Source name<input value={draft.name} onChange={(event) => setDraft({ ...draft, name: event.target.value })} /></label>
          <label>Source URL<input type="url" value={draft.url} onChange={(event) => setDraft({ ...draft, url: event.target.value })} /></label>
          <label>Source reference<input value={draft.reference} onChange={(event) => setDraft({ ...draft, reference: event.target.value })} /></label>
          <p>Publishing needs a source name plus a URL or reference. {editing?.review_status === "published" && "Saving moves this published tag back to draft."}</p>
          <div className="tag-actions"><button type="submit" className="primary">Save tag draft</button>
            {draft !== emptyDraft && <button type="button" onClick={() => setDraft(emptyDraft)}>Cancel</button>}</div>
        </fieldset>
      </form>}
  </section>;
}
