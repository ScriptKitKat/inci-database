"use client";

import Link from "next/link";
import { useState } from "react";
import { useRouter } from "next/navigation";
import { editIngredientAction, type IngredientEdit } from "@/app/ingredient-workspace-actions";
import { addIngredientFunctionAction } from "@/app/actions";
import { ingredientRatings, isIngredientRating, type IngredientRating } from "@/lib/ingredient-rating";
import type { IngredientReviewDetail, IngredientWorkspace } from "@/lib/types";

export function IngredientWorkspaceEditor({ workspace, detail }: { workspace: IngredientWorkspace; detail: IngredientReviewDetail }) {
  const router = useRouter();
  const { ingredient, aliases, products } = workspace;
  const [rating, setRating] = useState<IngredientRating | "">(detail.information?.rating || "");
  const [functions, setFunctions] = useState(detail.information?.functions || []);
  const [catalog, setCatalog] = useState(detail.allowedFunctions);
  const [newFunction, setNewFunction] = useState("");
  const [name, setName] = useState(ingredient.inci_name);
  const [keepPreviousName, setKeepPreviousName] = useState<boolean | null>(null);
  const nameChanged = name.trim() !== ingredient.inci_name;
  const [slug, setSlug] = useState(ingredient.slug);
  const [facts, setFacts] = useState((detail.writeup?.quick_facts || []).join("\n"));
  const [summary, setSummary] = useState(detail.writeup?.summary || "");
  const [details, setDetails] = useState(detail.writeup?.details || "");
  const [alias, setAlias] = useState("");
  const [aliasType, setAliasType] = useState("synonym");
  const [language, setLanguage] = useState("en");
  const [reason, setReason] = useState("");
  const [confirmed, setConfirmed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");

  async function run(action: () => Promise<{ ok: boolean; error?: string }>) {
    setBusy(true); setError(""); setMessage("");
    try {
      const result = await action();
      if (!result.ok) { setError(result.error || "Could not save ingredient."); return; }
      setMessage("Ingredient saved."); router.refresh();
    } catch { setError("Could not save ingredient. Try again."); }
    finally { setBusy(false); }
  }
  function save(edit: IngredientEdit) { return run(() => editIngredientAction(ingredient.id, edit)); }

  return <div className="form-stack">
    <p>{ingredient.retired ? "Retired · Hidden from app search and matching" : "Active"}</p>
    {ingredient.retired_reason && <p>Retirement reason: {ingredient.retired_reason}</p>}
    {error && <p role="alert">{error}</p>}{message && <p role="status">{message}</p>}
    <section><form onSubmit={(event) => { event.preventDefault(); if (nameChanged && keepPreviousName === null) return; save({ kind: "rename", name, slug, ...(nameChanged && keepPreviousName !== null ? { keepPreviousName } : {}) }); }}>
      <fieldset disabled={busy}><legend>Rename ingredient</legend>
        <label>INCI name<input value={name} required onChange={(event) => { setName(event.target.value); setKeepPreviousName(null); }} /></label>
        <label>Slug<input value={slug} onChange={(event) => setSlug(event.target.value)} /></label><p>Leave slug blank to generate one. When changing the INCI name, choose whether to keep the previous name as another name.</p>
        {nameChanged && <fieldset><legend>Previous INCI name (required)</legend>
          <label><input type="radio" name="keepPreviousName" required checked={keepPreviousName === true} onChange={() => setKeepPreviousName(true)} />Keep the old name as another name so scans still match it</label>
          <label><input type="radio" name="keepPreviousName" required checked={keepPreviousName === false} onChange={() => setKeepPreviousName(false)} />Drop the old name so scans will not match it unless it is already another name</label>
        </fieldset>}
        <button type="submit" disabled={nameChanged && keepPreviousName === null}>Save name and slug</button>
      </fieldset>
    </form></section>
    <section><form onSubmit={(event) => { event.preventDefault(); save({ kind: "information", rating: rating || null, functions }); }}>
      <fieldset disabled={busy}><legend>Rating and functions</legend>
        <label>Workspace rating<select value={rating} onChange={(event) => setRating(isIngredientRating(event.target.value) ? event.target.value : "")}>
          <option value="">Unrated</option>{ingredientRatings.map((entry) => <option key={entry.value} value={entry.value}>{entry.label}</option>)}
        </select></label>
        <div className="function-grid">{[...new Set([...catalog, ...(detail.information?.functions || [])])].map((value) => <label key={value}>
          <input type="checkbox" checked={functions.includes(value)} disabled={!catalog.includes(value) && !functions.includes(value)} onChange={(event) => setFunctions((current) => event.target.checked ? [...current, value] : current.filter((f) => f !== value))} />{value.replaceAll("_", " ")}{!catalog.includes(value) && " (retired)"}
        </label>)}</div>
        <div className="add-function"><label>New workspace function<input value={newFunction} onChange={(event) => setNewFunction(event.target.value)} /></label>
          <button type="button" disabled={!newFunction.trim()} onClick={() => run(async () => {
            const result = await addIngredientFunctionAction(ingredient.id, newFunction);
            if (result.ok) { setCatalog((current) => [...new Set([...current, result.function])]); setFunctions((current) => [...new Set([...current, result.function])]); setNewFunction(""); }
            return result;
          })}>Add workspace function</button></div>
        <button type="submit">Save rating and functions</button>
      </fieldset>
    </form></section>
    <section><form onSubmit={(event) => { event.preventDefault(); save({ kind: "writeup", quickFacts: facts.split("\n"), summary, details }); }}>
      <fieldset disabled={busy}><legend>Writeups</legend>
        <p>Editorial status: {String(detail.writeup?.editorial_metadata.status || "Not set")}</p>
        <label>Workspace quick facts (one per line)<textarea value={facts} onChange={(event) => setFacts(event.target.value)} /></label>
        <label>Workspace summary<textarea maxLength={2000} value={summary} onChange={(event) => setSummary(event.target.value)} /></label>
        <label>Workspace details<textarea maxLength={10000} value={details} onChange={(event) => setDetails(event.target.value)} /></label>
        <button type="submit">Save writeups</button>
      </fieldset>
    </form></section>
    <section><h2>Aliases</h2>{aliases.length ? <ul>{aliases.map((entry) => <li key={`${entry.alias}:${entry.language}`}>
      {entry.alias} · {entry.alias_type} · {entry.language} <button disabled={busy} onClick={() => save({ kind: "removeAlias", alias: entry.alias, language: entry.language })}>Remove {entry.alias} ({entry.language})</button>
    </li>)}</ul> : <p>No aliases yet.</p>}
      <form onSubmit={(event) => { event.preventDefault(); save({ kind: "addAlias", alias, aliasType, language }); }}><fieldset disabled={busy}>
        <legend>Add alias</legend><label>Alias<input value={alias} required onChange={(event) => setAlias(event.target.value)} /></label>
        <label>Alias type<select value={aliasType} onChange={(event) => setAliasType(event.target.value)}>{["inci", "trade", "common", "iupac", "synonym", "typo", "translation"].map((value) => <option key={value}>{value}</option>)}</select></label>
        <label>Language<input value={language} onChange={(event) => setLanguage(event.target.value)} /></label><button type="submit">Add alias</button>
      </fieldset></form>
    </section>
    <section><h2>Used in {products.length} products</h2>{products.length ? <ul>{products.map((product) => <li key={product.id}>
      <Link href={`/products/recent/${product.id}`}>{product.name}</Link> · {product.published ? "Published" : "Pulled back / not published"}
    </li>)}</ul> : <p>No products use this ingredient.</p>}</section>
    <section><fieldset disabled={busy}><legend>{ingredient.retired ? "Restore ingredient" : "Retire ingredient"}</legend>
      {!ingredient.retired && products.length > 0 && <p role="note">Warning: used in {products.length} products. Retirement hides this ingredient from their app formulas immediately.</p>}
      <label>{ingredient.retired ? "Restore" : "Retire"} reason (at least 10 characters)<textarea value={reason} onChange={(event) => { setReason(event.target.value); setConfirmed(false); }} /></label>
      <label><input type="checkbox" checked={confirmed} onChange={(event) => setConfirmed(event.target.checked)} />{ingredient.retired ? "Confirm restoring this ingredient" : `Confirm retiring this ingredient${products.length ? ` used in ${products.length} products` : ""}`}</label>
      <button className="danger" disabled={!confirmed || reason.trim().length < 10} onClick={() => run(async () => {
        const result = await editIngredientAction(ingredient.id, { kind: ingredient.retired ? "restore" : "retire", reason });
        if (result.ok) { setReason(""); setConfirmed(false); }
        return result;
      })}>{ingredient.retired ? "Restore" : "Retire"}</button>
    </fieldset></section>
  </div>;
}
