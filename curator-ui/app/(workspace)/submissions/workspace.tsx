"use client";
import type { SubmissionDetailData } from "@/lib/shared/detail-data";
import { callRpc } from "@/app/actions";
import { ActivityTimeline } from "@/components/ActivityTimeline";
import { BrandPicker } from "@/components/BrandPicker";
import { IngredientPicker } from "@/components/IngredientPicker";
import { useMutation } from "@/components/mutations";
import type { BrandChoice, Submission } from "@/lib/shared/types";
import {
  applyTokenOrder,
  ingredientDisplayName,
  moveToken,
  reviewTokens,
  shiftToken,
} from "@/lib/shared/workspace";
import Image from "next/image";
import Link from "next/link";
import { useMemo, useState, type ReactNode } from "react";
import { useSubmissionDraft } from "./use-draft";
import type { DraftToken } from "@/lib/shared/submission-draft/payload";

function EditToken({
  token,
  onSaved,
}: {
  token: DraftToken;
  onSaved: (text: string) => void;
}) {
  const [text, setText] = useState(token.raw_text);
  const [editing, setEditing] = useState(false);
  if (!editing)
    return (
      <span>
        {ingredientDisplayName(token.raw_text)}{" "}
        <button type="button" onClick={() => setEditing(true)}>
          Edit
        </button>
      </span>
    );
  return (
    <div>
      <form
        onSubmit={(event) => {
          event.preventDefault();
          if (!text.trim()) return;
          onSaved(text.trim());
          setEditing(false);
        }}
      >
        <label>
          Ingredient label text
          <input
            value={text}
            required
            onChange={(event) => setText(event.target.value)}
          />
        </label>
        <button type="submit">Save label</button>
      </form>
      <button
        type="button"
        onClick={() => {
          setText(token.raw_text);
          setEditing(false);
        }}
      >
        Cancel
      </button>
    </div>
  );
}
function AddToken({
  onAdd,
  data,
}: {
  onAdd: (text: string, ingredientId: string | null) => void;
  data: SubmissionDetailData;
}) {
  const [text, setText] = useState("");
  const [ingredientId, setIngredientId] = useState<string | null>(null);
  const rawText =
    text.trim() ||
    data.ingredients.find((i) => i.id === ingredientId)?.inci_name ||
    "";
  return (
    <div className="stack">
      <div className="row">
        <input
          aria-label="New ingredient label text"
          placeholder="Type label text…"
          value={text}
          onChange={(e) => setText(e.target.value)}
        />
        <IngredientPicker
          data={data}
          value={ingredientId}
          onChange={setIngredientId}
          label="Match an existing ingredient (optional)"
        />
        <button
          type="button"
          disabled={!rawText}
          onClick={() => {
            onAdd(rawText, ingredientId);
            setText("");
            setIngredientId(null);
          }}
        >
          + Add ingredient
        </button>
      </div>
    </div>
  );
}
function RejectPanel({
  submission,
  data,
  suggestedDuplicate,
  beforeDecision,
}: {
  submission: Submission;
  data: SubmissionDetailData;
  suggestedDuplicate: string | null;
  beforeDecision: () => Promise<boolean>;
}) {
  const mutation = useMutation();
  const [reason, setReason] = useState("");
  const decide = (params: Record<string, unknown>) =>
    mutation.run(async () => {
      if (!(await beforeDecision()))
        return { error: "Save the draft before deciding this submission" };
      return callRpc("decide_submission", { p_id: submission.id, ...params });
    });
  const [duplicateId, setDuplicateId] = useState(suggestedDuplicate ?? "");
  const [query, setQuery] = useState("");
  const products = data.products.filter(
    (p) =>
      p.id === duplicateId ||
      p.name.toLowerCase().includes(query.trim().toLowerCase()),
  );
  const brandName = (id: string) => data.brands.find((b) => b.id === id)?.name;
  return (
    <section className="panel">
      <h3>Reject submission</h3>
      <form
        onSubmit={(event) => {
          event.preventDefault();
          decide({ p_status: "rejected", p_reason: reason });
        }}
      >
        <label>
          Rejection reason
          <input
            value={reason}
            required
            onChange={(event) => setReason(event.target.value)}
          />
        </label>
        <button disabled={mutation.pending}>Reject submission</button>
      </form>
      <h3>Already in database (duplicate)</h3>
      <input
        aria-label="Search existing products"
        placeholder="Search existing products…"
        value={query}
        onChange={(e) => setQuery(e.target.value)}
      />
      <div className="stack">
        {products.slice(0, 12).map((p) => (
          <label className="check" key={p.id}>
            <input
              type="radio"
              name="duplicate"
              checked={duplicateId === p.id}
              onChange={() => setDuplicateId(p.id)}
            />
            {brandName(p.brand_id)} · {p.name}
            {p.id === suggestedDuplicate && (
              <span className="chip">Suggested by worker</span>
            )}
          </label>
        ))}
        {!products.length && <small>No matching products.</small>}
      </div>
      {duplicateId ? (
        <button
          disabled={mutation.pending}
          onClick={() =>
            decide({ p_status: "duplicate", p_product_id: duplicateId })
          }
        >
          Already in database (duplicate)
        </button>
      ) : (
        <small>Pick the existing product to mark this as a duplicate.</small>
      )}
      {mutation.feedback}
    </section>
  );
}
function SubmissionReview({
  submission,
  data,
  children,
}: {
  submission: Submission;
  data: SubmissionDetailData;
  children?: ReactNode;
}) {
  const initial = useMemo(() => {
    const existing = data.brands.find(
      (b) => b.name.toLowerCase() === submission.brand_name.toLowerCase(),
    );
    const identity = submission.curator_draft;
    return {
      brand: identity
        ? identity.brand
        : existing
          ? { id: existing.id }
          : { name: submission.brand_name },
      productName: identity?.productName ?? submission.product_name,
      barcode:
        identity?.barcode ??
        data.products.find((p) => p.id === submission.product_id)?.barcode ??
        "",
      tokens: reviewTokens(data.submission_tokens, submission.id).map(
        (token, position) => ({
          id: token.id,
          position,
          raw_text: token.raw_text,
          resolution: token.resolution,
          ingredient_id: token.ingredient_id,
          is_optional: token.evidence?.is_optional ?? false,
        }),
      ),
    };
  }, [data, submission]);
  const draft = useSubmissionDraft(submission.id, initial);
  const { brand, productName, barcode, tokens } = draft.draft;
  const [dragging, setDragging] = useState<string | null>(null);
  const [dropTarget, setDropTarget] = useState<string | null>(null);
  const [rejecting, setRejecting] = useState(false);
  const tokenMutation = useMutation();
  const tokenIds = tokens.map((t) => t.id);
  const updateTokens = (next: DraftToken[]) =>
    draft.update({
      ...draft.draft,
      tokens: next.map((token, position) => ({ ...token, position })),
    });
  const reorder = (next: string[]) =>
    updateTokens(applyTokenOrder(tokens, next));
  const edit = (id: string, change: Partial<DraftToken>) =>
    updateTokens(
      tokens.map((token) =>
        token.id === id ? { ...token, ...change } : token,
      ),
    );
  const label = (id: string, raw_text: string) => {
    const ingredient = data.ingredients.find(
      (ingredient) =>
        !ingredient.merged_into_id &&
        ingredient.inci_name.toLowerCase() === raw_text.toLowerCase(),
    );
    edit(id, {
      raw_text,
      ingredient_id: ingredient?.id ?? null,
      resolution: ingredient ? "matched" : "pending",
    });
  };
  const editable = submission.status === "ready";
  const duplicateNames = editable
    ? tokens
      .filter(
        (token, index) =>
          token.resolution !== "junk" &&
          ((token.resolution === "new" &&
            data.ingredients.some(
              (ingredient) =>
                ingredient.inci_name.toLowerCase() ===
                token.raw_text.trim().toLowerCase(),
            )) ||
            tokens
              .slice(0, index)
              .some(
                (other) =>
                  other.resolution !== "junk" &&
                  ((token.ingredient_id &&
                    other.ingredient_id === token.ingredient_id) ||
                    other.raw_text.trim().toLowerCase() ===
                      token.raw_text.trim().toLowerCase()),
              )),
      )
      .map((token) => token.raw_text)
    : [];
  const duplicate = data.audit_log.find(
    (a) => a.entity_id === submission.id && a.action === "suggest_duplicate",
  )?.after?.product_id;
  const suggestedDuplicate = typeof duplicate === "string" ? duplicate : null;
  const decidable = ["ready", "pending"].includes(submission.status);
  const approvable =
    !(submission.check_status === "flagged" && !submission.flags_acknowledged_at) &&
    !!brand &&
    !!productName.trim() &&
    tokens.length > 0 &&
    !tokens.some(
      (t) =>
        t.resolution === "pending" ||
        (t.resolution === "matched" && !t.ingredient_id),
    );
  return (
    <fieldset
      disabled={draft.approving}
      style={{ border: 0, padding: 0, minWidth: 0 }}
    >
      <Link href="/submissions">← All submissions</Link>
      <header className="toolbar">
        <div>
          <span className="eyebrow">
            SUBMISSION REVIEW / {submission.status}
          </span>
          <h1>{submission.product_name}</h1>
          <p>
            Submitted brand: <strong>{submission.brand_name}</strong>
          </p>
        </div>
        <span className="chip">
          {new Date(submission.created_at).toLocaleDateString()}
        </span>
      </header>
      <div className="row" role="status">
        {draft.saving
          ? "Saving…"
          : draft.dirty
            ? "Unsaved edits"
            : "Draft saved"}
        {draft.dirty && (
          <button
            type="button"
            disabled={draft.saving}
            onClick={() => void draft.flush()}
          >
            Save draft
          </button>
        )}
      </div>
      {draft.error && (
        <p role="alert" className="feedback error">
          {draft.error}
        </p>
      )}
      {!!submission.check_flags?.length && (
        <section className="panel" aria-label="Verification flags">
          <h2>Verification flags</h2>
          {submission.check_flags.map((flag, index) => (
            <p key={index}>
              <span className="chip">{flag.severity}</span> {flag.message}
            </p>
          ))}
          {editable && !submission.flags_acknowledged_at && (
            <button
              disabled={tokenMutation.pending || draft.dirty || draft.saving}
              onClick={() => tokenMutation.run(() =>
                callRpc("acknowledge_submission_flags", { p_id: submission.id }),
              )}
            >
              Acknowledge flags
            </button>
          )}
          {submission.flags_acknowledged_at && <p>Flags acknowledged.</p>}
        </section>
      )}
      {suggestedDuplicate && (
        <p className="notice">
          The worker suggested a duplicate.{" "}
          <Link href={`/products?id=${suggestedDuplicate}`}>
            Review existing product →
          </Link>
        </p>
      )}
      <div className="photos">
        {data.submission_photos
          .filter((p) => p.submission_id === submission.id)
          .sort((a, b) => a.sort_order - b.sort_order)
          .map((p) => (
            <figure key={p.storage_path}>
              {p.url ? (
                <a href={p.url} target="_blank" rel="noreferrer">
                  <Image
                    unoptimized
                    width={480}
                    height={320}
                    src={p.url}
                    alt={
                      p.sort_order === 0
                        ? "Front photo"
                        : "Ingredient label photo"
                    }
                  />
                </a>
              ) : (
                <p className="notice">Photo unavailable</p>
              )}
              <figcaption>
                {p.sort_order === 0 ? "Front" : "Ingredient label"}
              </figcaption>
            </figure>
          ))}
      </div>
      <section className="panel">
        <h2>Product identity</h2>
        <div className="grid">
          <div>
            <label>Brand</label>
            {editable ? (
              <BrandPicker
                brands={data.brands}
                value={brand}
                onChange={(brand: BrandChoice | null) =>
                  draft.update({ ...draft.draft, brand })
                }
              />
            ) : (
              submission.brand_name
            )}
          </div>
          <label>
            Product name
            <input
              name="product_name"
              value={productName}
              onChange={(event) =>
                draft.update({
                  ...draft.draft,
                  productName: event.target.value,
                })
              }
              required
              disabled={!editable}
            />
          </label>
          <label>
            Barcode
            <input
              name="barcode"
              disabled={!editable}
              value={barcode}
              onChange={(event) =>
                draft.update({ ...draft.draft, barcode: event.target.value })
              }
            />
          </label>
        </div>
      </section>
      <section className="panel">
        <h2>Ingredient resolution</h2>
        {decidable && (
          <button
            disabled={tokenMutation.pending}
            onClick={() =>
              tokenMutation.run(async () => {
                if (!(await draft.flush()))
                  return {
                    error: "Save the draft before running the matcher",
                  };
                return callRpc("rematch_submission_tokens", {
                  p_submission_id: submission.id,
                });
              })
            }
          >
            Re-run matcher
          </button>
        )}
        <p className="muted">
          Link a match, create a new unverified ingredient, or exclude junk.
          Open a linked ingredient to verify or draft.
        </p>
        <div className="table-scroll">
          <table>
            <thead>
              <tr>
                {editable && <th aria-label="Order" />}
                <th>Label token</th>
                <th>Resolution</th>
                <th>Ingredient</th>
                <th>Review</th>
              </tr>
            </thead>
            <tbody>
              {tokens.map((token, index) => {
                const ingredient = data.ingredients.find(
                  (i) => i.id === token.ingredient_id,
                );
                return (
                  <tr
                    key={token.id}
                    className={[
                      dragging === token.id ? "dragging" : "",
                      dropTarget === token.id && dragging !== token.id
                        ? "drop-target"
                        : "",
                    ]
                      .filter(Boolean)
                      .join(" ")}
                    onDragOver={(event) => {
                      if (!dragging) return;
                      event.preventDefault();
                      event.dataTransfer.dropEffect = "move";
                      setDropTarget(token.id);
                    }}
                    onDrop={(event) => {
                      event.preventDefault();
                      const from = dragging;
                      setDragging(null);
                      setDropTarget(null);
                      if (from) reorder(moveToken(tokenIds, from, token.id));
                    }}
                  >
                    {editable && (
                      <td className="token-order">
                        <button
                          type="button"
                          className="drag-handle"
                          draggable
                          aria-label={`Drag ${token.raw_text} to reorder`}
                          title="Drag to reorder, or use arrow keys"
                          onDragStart={(event) => {
                            event.dataTransfer.setData("text/plain", token.id);
                            event.dataTransfer.effectAllowed = "move";
                            setDragging(token.id);
                          }}
                          onDragEnd={() => {
                            setDragging(null);
                            setDropTarget(null);
                          }}
                          onKeyDown={(event) => {
                            if (event.key === "ArrowUp") {
                              event.preventDefault();
                              reorder(shiftToken(tokenIds, token.id, -1));
                            }
                            if (event.key === "ArrowDown") {
                              event.preventDefault();
                              reorder(shiftToken(tokenIds, token.id, 1));
                            }
                          }}
                        >
                          ⠿
                        </button>
                        <button
                          type="button"
                          aria-label={`Move ${token.raw_text} up`}
                          disabled={index === 0}
                          onClick={() =>
                            reorder(shiftToken(tokenIds, token.id, -1))
                          }
                        >
                          ↑
                        </button>
                        <button
                          type="button"
                          aria-label={`Move ${token.raw_text} down`}
                          disabled={index === tokens.length - 1}
                          onClick={() =>
                            reorder(shiftToken(tokenIds, token.id, 1))
                          }
                        >
                          ↓
                        </button>
                      </td>
                    )}
                    <td>
                      {index + 1}.{" "}
                      {decidable ? (
                        <EditToken
                          key={token.raw_text}
                          token={token}
                          onSaved={(text) => label(token.id, text)}
                        />
                      ) : (
                        ingredientDisplayName(token.raw_text)
                      )}
                    </td>
                    <td>
                      {submission.check_flags
                        ?.filter((flag) => flag.token_positions.includes(index))
                        .map((flag, flagIndex) => (
                          <p key={flagIndex}>
                            <span className="chip">{flag.severity}</span> {flag.message}
                          </p>
                        ))}
                      <select
                        aria-label={`Resolution for ${token.raw_text}`}
                        value={token.resolution}
                        disabled={!editable}
                        onChange={(e) =>
                          edit(token.id, {
                            resolution: e.target.value,
                            ingredient_id:
                              e.target.value === "matched"
                                ? token.ingredient_id
                                : null,
                          })
                        }
                      >
                        <option value="pending">Unmatched</option>
                        <option value="matched">Matched</option>
                        <option value="new">New</option>
                        <option value="junk">Junk</option>
                      </select>
                      {ingredient && (
                        <small>
                          {ingredient.verified_at ? "Verified" : "Unverified"}
                        </small>
                      )}
                    </td>
                    <td>
                      <IngredientPicker
                        data={data}
                        value={token.ingredient_id}
                        disabled={!editable}
                        onChange={(id) =>
                          edit(token.id, {
                            ingredient_id: id,
                            resolution: id ? "matched" : "pending",
                          })
                        }
                      />
                    </td>
                    <td>
                      <div className="row">
                        {ingredient && (
                          <Link
                            href={`/submissions?id=${submission.id}&ingredient=${ingredient.id}`}
                            prefetch={false}
                            scroll={false}
                          >
                            AI Draft / Verify →
                          </Link>
                        )}
                        {editable && (
                          <button
                            type="button"
                            className="danger"
                            aria-label={`Delete ${token.raw_text}`}
                            onClick={() =>
                              updateTokens(
                                tokens.filter((row) => row.id !== token.id),
                              )
                            }
                          >
                            Delete
                          </button>
                        )}
                      </div>
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
        {tokenMutation.feedback}
        {!!duplicateNames.length && (
          <p role="alert" className="feedback error">
            Check duplicate ingredients: {duplicateNames.join(", ")}
          </p>
        )}
        {editable && (
          <AddToken
            data={data}
            onAdd={(raw_text, ingredient_id) =>
              updateTokens([
                ...tokens,
                {
                  id: crypto.randomUUID(),
                  position: tokens.length,
                  raw_text,
                  ingredient_id,
                  resolution: ingredient_id ? "matched" : "new",
                  is_optional: false,
                },
              ])
            }
          />
        )}
      </section>
      {decidable && (
        <div className="row">
          {editable && (
            <button
              className="primary"
              disabled={draft.saving || !approvable}
              onClick={() => void draft.flush(true)}
            >
              Approve
            </button>
          )}
          <button
            aria-expanded={rejecting}
            onClick={() => setRejecting(!rejecting)}
          >
            Reject
          </button>
        </div>
      )}
      {decidable && rejecting && (
        <RejectPanel
          submission={submission}
          data={data}
          suggestedDuplicate={suggestedDuplicate}
          beforeDecision={() => draft.flush()}
        />
      )}
      <h2>Activity</h2>
      <ActivityTimeline data={data} entityId={submission.id} />
      {children}
    </fieldset>
  );
}
export function SubmissionsWorkspace({
  data,
  id,
  children,
}: {
  data: SubmissionDetailData;
  id: string;
  children?: ReactNode;
}) {
  const selected = data.submissions.find((s) => s.id === id);
  if (selected)
    return (
      <SubmissionReview key={selected.id} submission={selected} data={data}>
        {children}
      </SubmissionReview>
    );
  return null;
}
