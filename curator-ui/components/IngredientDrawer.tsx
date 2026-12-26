"use client";
import { ingredientDisplayName } from "@/lib/shared/workspace";
import Link from "next/link";
import { useState } from "react";
import { autoVerifyCosing, callRpc, runDrafts } from "@/app/actions";
import type { Ingredient, Snapshot } from "@/lib/shared/types";
import {
  cosingRefFromUrl,
  syncCosingSource,
  type CosingSource,
} from "@/lib/shared/workspace";
import { IngredientPicker } from "./IngredientPicker";
import { useMutation } from "./mutations";
import { DraftEditor } from "./DraftEditor";
import { DraftSectionPicker } from "./DraftSectionPicker";
import { draftSections, type DraftSection } from "@/lib/shared/catalog";
import { IngredientSections } from "./IngredientSections";
import { DeleteRecord } from "./DeleteRecord";

export function VerifyIngredient({
  ingredient,
  onDraft,
  data,
}: {
  ingredient: Ingredient;
  onDraft?: () => void;
  data: Snapshot;
}) {
  const [source, setSource] = useState<CosingSource>(() =>
    syncCosingSource(
      { url: "", ref: "" },
      {
        ref:
          ingredient.cosing_ref_no ||
          data.ingredient_sources
            .filter((s) => s.ingredient_id === ingredient.id)
            .map((s) =>
              cosingRefFromUrl(
                data.sources.find((row) => row.id === s.source_id)?.url ?? "",
              ),
            )
            .find(Boolean) ||
          "",
      },
    ),
  );
  const [draftAfter, setDraftAfter] = useState(false);
  const mutation = useMutation();
  if (ingredient.verified_at)
    return (
      <section className="panel">
        <h3>Verified ingredient</h3>
        <p>Verified {new Date(ingredient.verified_at).toLocaleDateString()}</p>
      </section>
    );
  return (
    <section className="panel">
      <h3>Verify existence</h3>
      <form
        className="stack"
        onSubmit={(e) => {
          e.preventDefault();
          mutation.run(
            () =>
              source.ref.trim() || cosingRefFromUrl(source.url)
                ? autoVerifyCosing(
                    ingredient.id,
                    source.ref.trim() ||
                      cosingRefFromUrl(source.url) ||
                      undefined,
                  )
                : callRpc("verify_ingredient", {
                    p_id: ingredient.id,
                    p_source_url: source.url.trim(),
                    p_cosing_ref_no: source.ref.trim() || null,
                  }),
            () => {
              if (draftAfter) onDraft?.();
            },
          );
        }}
      >
        <div className="grid">
          <label>
            Existence source URL
            <input
              type="url"
              required
              value={source.url}
              onChange={(e) =>
                setSource(syncCosingSource(source, { url: e.target.value }))
              }
            />
          </label>
          <label>
            CosIng reference
            <input
              value={source.ref}
              onChange={(e) =>
                setSource(syncCosingSource(source, { ref: e.target.value }))
              }
            />
          </label>
        </div>
        <div className="row">
          <button
            disabled={mutation.pending}
            onClick={() => setDraftAfter(false)}
          >
            Verify
          </button>
          {onDraft && (
            <button
              className="primary"
              disabled={mutation.pending}
              onClick={() => setDraftAfter(true)}
            >
              Verify + Run AI Draft →
            </button>
          )}
        </div>
        {mutation.feedback}
      </form>
    </section>
  );
}
export function MergeIngredient({
  ingredient,
  data,
}: {
  ingredient: Ingredient;
  data: Snapshot;
}) {
  const [target, setTarget] = useState<string | null>(null);
  const mutation = useMutation();
  return (
    <details className="panel">
      <summary>Merge into…</summary>
      <form
        className="stack"
        onSubmit={(e) => {
          e.preventDefault();
          const reason = String(new FormData(e.currentTarget).get("reason"));
          if (target)
            mutation.run(() =>
              callRpc("merge_ingredient", {
                p_source: ingredient.id,
                p_target: target,
                p_reason: reason,
              }),
            );
        }}
      >
        <IngredientPicker
          data={data}
          value={target}
          onChange={setTarget}
          exclude={ingredient.id}
          label="Merge into…"
        />
        <label>
          Reason
          <input name="reason" required />
        </label>
        <button disabled={!target || mutation.pending}>Merge ingredient</button>
        {mutation.feedback}
      </form>
    </details>
  );
}
export function IngredientReferences({
  ingredient,
  data,
}: {
  ingredient: Ingredient;
  data: Snapshot;
}) {
  const formulas = new Set(
    data.product_ingredients
      .filter((pi) => pi.ingredient_id === ingredient.id)
      .map((pi) => pi.formula_id),
  );
  const products = new Set(
    data.product_formulas
      .filter((f) => formulas.has(f.id))
      .map((f) => f.product_id),
  );
  const submissions = new Set(
    data.submission_tokens
      .filter(
        (t) =>
          t.ingredient_id === ingredient.id ||
          t.suggested_ingredient_id === ingredient.id,
      )
      .map((t) => t.submission_id),
  );
  const lookup = data.audit_log.find(
    (a) =>
      a.entity_type === "cosing_lookup" &&
      String(a.after?.name).trim().toLowerCase() ===
        ingredient.inci_name.trim().toLowerCase(),
  );
  const result = lookup?.after?.result;
  const cached =
    result && typeof result === "object"
      ? (result as Record<string, unknown>)
      : null;
  return (
    <section className="panel">
      <h3>References & CosIng cache</h3>
      <p>
        {cached
          ? `CosIng: ${String(cached.inci_name ?? ingredient.inci_name)} · Reference ${String(cached.ref_no ?? "unavailable")}`
          : lookup
            ? "The cached CosIng search found no exact match. You can verify with another existence source."
            : "No cached CosIng lookup. Supply an existence source to verify."}
      </p>
      <div className="stack">
        {data.products
          .filter((p) => products.has(p.id))
          .map((p) => (
            <Link key={p.id} href={`/products?id=${p.id}`}>
              {p.name}
            </Link>
          ))}
        {data.submissions
          .filter((s) => submissions.has(s.id))
          .map((s) => (
            <Link key={s.id} href={`/submissions?id=${s.id}`}>
              {s.brand_name} · {s.product_name}
            </Link>
          ))}
        {!products.size && !submissions.size && (
          <small>No linked products or submissions.</small>
        )}
      </div>
    </section>
  );
}
export function IngredientDrawer({
  id,
  data,
  onClose,
}: {
  id: string;
  data: Snapshot;
  onClose: () => void;
}) {
  const ingredient = data.ingredients.find((i) => i.id === id);
  const mutation = useMutation();
  const [sections, setSections] = useState<DraftSection[]>([...draftSections]);
  if (!ingredient) return null;
  return (
    <div className="drawer-backdrop" onClick={onClose}>
      <section
        role="dialog"
        aria-modal="true"
        aria-label={`${ingredientDisplayName(ingredient.inci_name)} AI Draft / Verify`}
        className="drawer"
        onClick={(e) => e.stopPropagation()}
        onKeyDown={(e) => {
          if (e.key === "Escape") onClose();
          if (e.key === "Tab") {
            const items = Array.from(
              e.currentTarget.querySelectorAll<HTMLElement>(
                "button:not(:disabled),a,input:not(:disabled),select:not(:disabled),textarea:not(:disabled),summary",
              ),
            );
            const first = items[0],
              last = items[items.length - 1];
            if (e.shiftKey && document.activeElement === first) {
              e.preventDefault();
              last?.focus();
            } else if (!e.shiftKey && document.activeElement === last) {
              e.preventDefault();
              first?.focus();
            }
          }
        }}
      >
        <header>
          <div>
            <span className="eyebrow">AI DRAFT / VERIFY</span>
            <h2>{ingredientDisplayName(ingredient.inci_name)}</h2>
          </div>
          <button
            autoFocus
            onClick={onClose}
            aria-label="Close ingredient drawer"
          >
            ×
          </button>
        </header>
        <Link href={`/ingredients?id=${id}`}>Open full ingredient page →</Link>
        {ingredient.merged_into_id ? (
          <p className="notice">
            Merged into{" "}
            <Link href={`/ingredients?id=${ingredient.merged_into_id}`}>
              another ingredient
            </Link>
            .
          </p>
        ) : (
          <>
            <VerifyIngredient ingredient={ingredient} data={data} />
            <IngredientReferences ingredient={ingredient} data={data} />
            <section className="panel">
              <h3>On-demand AI draft</h3>
              <p>Drafts remain pending until you publish them.</p>
              <details>
                <summary>Choose sections to draft</summary>
                <DraftSectionPicker
                  value={sections}
                  onChange={setSections}
                  data={data}
                  ingredientId={id}
                />
              </details>
              <button
                disabled={
                  !ingredient.verified_at ||
                  mutation.pending ||
                  sections.length === 0
                }
                onClick={() =>
                  mutation.run(() =>
                    runDrafts([id], false, undefined, sections),
                  )
                }
              >
                {mutation.pending ? "Drafting…" : "Run Instant AI Draft"}
              </button>
              {mutation.feedback}
            </section>
            {data.ingredient_drafts
              .filter((d) => d.ingredient_id === id && d.status === "pending")
              .map((d) => (
                <DraftEditor key={d.id} draft={d} data={data} />
              ))}
            <IngredientSections ingredient={ingredient} data={data} />
            <MergeIngredient ingredient={ingredient} data={data} />
            <DeleteRecord
              name="delete_ingredient"
              id={ingredient.id}
              label={ingredientDisplayName(ingredient.inci_name)}
              listHref="/ingredients"
              note="This permanently deletes the ingredient and its details. It is refused while the ingredient is used in a product formula or is a merge target; use Merge into instead."
            />
          </>
        )}
      </section>
    </div>
  );
}
