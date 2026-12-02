"use client";

import { useId, useState, useTransition } from "react";
import { addIngredientFunctionAction, publishIngredientReviewAction, retryIngredientReviewAction, skipIngredientReviewAction } from "@/app/actions";
import { ingredientRatings, isIngredientRating, type IngredientRating } from "@/lib/ingredient-rating";
import type { IngredientReviewDetail } from "@/lib/types";

export function IngredientReviewForm({ detail }: { detail: IngredientReviewDetail }) {
  const functionsId = useId();
  const proposal = detail.proposal;
  const proposedRating = proposal?.rating;
  const proposedFunctions = Array.isArray(proposal?.functions)
    ? proposal.functions.filter((value): value is string => typeof value === "string" && detail.allowedFunctions.includes(value)) : [];
  const proposedFacts = Array.isArray(proposal?.quick_facts)
    ? proposal.quick_facts.filter((value): value is string => typeof value === "string" && Boolean(value.trim())) : [];
  const proposedSummary = typeof proposal?.summary === "string" ? proposal.summary.trim() : "";
  const proposedDetails = typeof proposal?.details === "string" ? proposal.details.trim() : "";
  const [rating, setRating] = useState<IngredientRating | "">((isIngredientRating(proposedRating) ? proposedRating : null) || detail.information?.rating || "");
  const [allowedFunctions, setAllowedFunctions] = useState(detail.allowedFunctions);
  const [newFunction, setNewFunction] = useState("");
  const [functions, setFunctions] = useState(proposedFunctions.length ? [...new Set(proposedFunctions)] : detail.information?.functions || []);
  const [facts, setFacts] = useState((proposedFacts.length ? [...new Set(proposedFacts)] : detail.writeup?.quick_facts || []).join("\n"));
  const [summary, setSummary] = useState(proposedSummary ? proposedSummary : detail.writeup?.summary || "");
  const [details, setDetails] = useState(proposedDetails ? proposedDetails : detail.writeup?.details || "");
  const [error, setError] = useState<string>();
  const [pending, startTransition] = useTransition();
  function run(action: () => Promise<{ ok: boolean; error?: string }>) {
    setError(undefined);
    startTransition(async () => {
      const result = await action();
      if (!result.ok) setError(result.error || "Could not update ingredient review.");
    });
  }
  function addFunction() {
    run(async () => {
      const result = await addIngredientFunctionAction(detail.ingredient.id, newFunction);
      if (result.ok) {
        const slug = result.function;
        setAllowedFunctions((current) => current.includes(slug) ? current : [...current, slug]);
        setFunctions((current) => current.includes(slug) ? current : [...current, slug]);
        setNewFunction("");
      }
      return result;
    });
  }
  function publish() {
    const quickFacts = facts.trim() ? facts.split("\n").map((fact) => fact.trim()) : [];
    if (quickFacts.length > 10 || quickFacts.some((fact) => !fact || fact.length > 500)
      || new Set(quickFacts).size !== quickFacts.length) {
      setError("Enter up to 10 unique, nonblank quick facts, each at most 500 characters.");
      return;
    }
    run(() => publishIngredientReviewAction(detail.ingredient.id, {
      rating: rating || null,
      functions,
      quick_facts: quickFacts,
      summary: summary.trim(),
      details: details.trim(),
    }));
  }
  return <form className="form-stack" onSubmit={(event) => { event.preventDefault(); publish(); }}>
    <h2>Curator edits</h2>
    <p>Empty fields keep existing draft values. Publishing requires functions, quick facts, summary, and details. Rating is optional.</p>
    {error && <p role="alert" className="error-banner">{error}</p>}
    <label>Rating<select value={rating} onChange={(event) => setRating(isIngredientRating(event.target.value) ? event.target.value : "")}>
      <option value="">Keep current rating or leave unrated</option>
      {ingredientRatings.map(({ value, label }) => <option key={value} value={value}>{label}</option>)}
    </select></label>
    <fieldset className="function-options">
      <legend>Functions</legend>
      <div className="function-grid">
        {[...new Set([...allowedFunctions, ...(detail.information?.functions || [])])].map((value) => <label key={value} htmlFor={`${functionsId}-${value}`}>
          <input id={`${functionsId}-${value}`} type="checkbox" disabled={!allowedFunctions.includes(value) && !functions.includes(value)} value={value} checked={functions.includes(value)}
            onChange={(event) => setFunctions((current) => event.target.checked ? [...current, value] : current.filter((selected) => selected !== value))} />
          {value.replaceAll("_", " ")}{!allowedFunctions.includes(value) && " (retired)"}
        </label>)}
      </div>
      <div className="add-function">
        <label>Add function<input value={newFunction} disabled={pending} onChange={(event) => setNewFunction(event.target.value)}
          onKeyDown={(event) => { if (event.key === "Enter") { event.preventDefault(); if (!pending && newFunction.trim()) addFunction(); } }} /></label>
        <button type="button" disabled={pending || !newFunction.trim()} onClick={addFunction}>Add function</button>
      </div>
    </fieldset>
    <label>Quick facts (one per line)<textarea value={facts} onChange={(event) => setFacts(event.target.value)} /></label>
    <label>Summary<textarea maxLength={2000} value={summary} onChange={(event) => setSummary(event.target.value)} /></label>
    <label>Details<textarea maxLength={10000} value={details} onChange={(event) => setDetails(event.target.value)} /></label>
    <div className="modal-actions">
      <button type="button" className="text-button" disabled={pending} onClick={() => run(() => retryIngredientReviewAction(detail.ingredient.id))}>Send back for retry</button>
      <button type="button" className="danger" disabled={pending} onClick={() => run(() => skipIngredientReviewAction(detail.ingredient.id))}>Dismiss</button>
      <button type="submit" className="primary" disabled={pending}>Approve &amp; publish</button>
    </div>
  </form>;
}
