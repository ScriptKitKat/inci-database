"use client";
import Link from "next/link";
import Image from "next/image";
import { useState } from "react";
import { useRouter } from "next/navigation";
import type {
  BrandChoice,
  Job,
  Snapshot,
  Submission,
  Token,
} from "@/lib/shared/types";
import {
  ingredientDisplayName,
  brandPayload,
  failedSubmissions,
  processingSubmissions,
  historyStatuses,
  applyTokenOrder,
  moveToken,
  reviewTokens,
  shiftToken,
  submissionRows,
  type HistoryStatus,
  type TokenEdit,
} from "@/lib/shared/workspace";
import { callRpc, retryAndRunWorker, runWorker } from "@/app/actions";
import { BrandPicker } from "@/components/BrandPicker";
import { IngredientPicker } from "@/components/IngredientPicker";
import { IngredientDrawer } from "@/components/IngredientDrawer";
import { ActivityTimeline } from "@/components/ActivityTimeline";
import { RpcButton, RpcForm, useMutation } from "@/components/mutations";

function EditToken({ token, onSaved }: { token: Token; onSaved: () => void }) {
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
      <RpcForm
        name="update_submission_token_text"
        params={{ p_token_id: token.id }}
        fields={[
          {
            name: "p_raw_text",
            label: "Ingredient label text",
            value: token.raw_text,
            required: true,
          },
        ]}
        label="Save label"
        onSaved={() => {
          onSaved();
          setEditing(false);
        }}
      />
      <button type="button" onClick={() => setEditing(false)}>
        Cancel
      </button>
    </div>
  );
}
function AddToken({
  submission,
  data,
}: {
  submission: Submission;
  data: Snapshot;
}) {
  const [text, setText] = useState("");
  const [ingredientId, setIngredientId] = useState<string | null>(null);
  const mutation = useMutation();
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
          disabled={!rawText || mutation.pending}
          onClick={() =>
            mutation.run(
              () =>
                callRpc("add_submission_token", {
                  p_submission_id: submission.id,
                  p_raw_text: rawText,
                  p_ingredient_id: ingredientId,
                  p_resolution: ingredientId ? "matched" : "new",
                }),
              () => {
                setText("");
                setIngredientId(null);
              },
            )
          }
        >
          + Add ingredient
        </button>
      </div>
      {mutation.feedback}
    </div>
  );
}
function RejectPanel({
  submission,
  data,
  suggestedDuplicate,
}: {
  submission: Submission;
  data: Snapshot;
  suggestedDuplicate: string | null;
}) {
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
      <RpcForm
        name="decide_submission"
        params={{ p_id: submission.id, p_status: "rejected" }}
        fields={[
          { name: "p_reason", label: "Rejection reason", required: true },
        ]}
        label="Reject submission"
      />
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
        <RpcButton
          name="decide_submission"
          params={{
            p_id: submission.id,
            p_status: "duplicate",
            p_product_id: duplicateId,
          }}
        >
          Already in database (duplicate)
        </RpcButton>
      ) : (
        <small>Pick the existing product to mark this as a duplicate.</small>
      )}
    </section>
  );
}
function SubmissionReview({
  submission,
  data,
}: {
  submission: Submission;
  data: Snapshot;
}) {
  const existing = data.brands.find(
    (b) => b.name.toLowerCase() === submission.brand_name.toLowerCase(),
  );
  const [brand, setBrand] = useState<BrandChoice | null>(
    existing ? { id: existing.id } : { name: submission.brand_name },
  );
  const [edits, setEdits] = useState<Record<string, TokenEdit>>({});
  const [order, setOrder] = useState<string[] | null>(null);
  const [dragging, setDragging] = useState<string | null>(null);
  const [dropTarget, setDropTarget] = useState<string | null>(null);
  const [reorderError, setReorderError] = useState("");
  const [reordering, setReordering] = useState(false);
  const [productName, setProductName] = useState(submission.product_name);
  const [barcode, setBarcode] = useState(
    data.products.find((p) => p.id === submission.product_id)?.barcode ?? "",
  );
  const [drawer, setDrawer] = useState<string | null>(null);
  const [rejecting, setRejecting] = useState(false);
  const mutation = useMutation();
  const tokenMutation = useMutation();
  const baseTokens = reviewTokens(
    data.submission_tokens,
    submission.id,
    edits,
  );
  const orderedTokens = applyTokenOrder(baseTokens, order);
  const tokens =
    orderedTokens === baseTokens
      ? baseTokens
      : orderedTokens.map((token, position) => ({ ...token, position }));
  const tokenIds = tokens.map((t) => t.id);
  const reorder = async (next: string[]) => {
    if (next.join() === tokenIds.join() || reordering) return;
    const previous = order;
    setOrder(next);
    setReorderError("");
    setReordering(true);
    try {
      const result = await callRpc("reorder_submission_tokens", {
        p_submission_id: submission.id,
        p_token_ids: next,
      });
      if (result.error) {
        setOrder(previous);
        setReorderError(result.error);
      }
    } catch (error) {
      setOrder(previous);
      setReorderError(error instanceof Error ? error.message : "Action failed");
    } finally {
      setReordering(false);
    }
  };
  const edit = (id: string, change: TokenEdit) =>
    setEdits((current) => ({ ...current, [id]: change }));
  const forget = (id: string) =>
    setEdits((current) =>
      Object.fromEntries(Object.entries(current).filter(([key]) => key !== id)),
    );
  const duplicate = data.audit_log.find(
    (a) => a.entity_id === submission.id && a.action === "suggest_duplicate",
  )?.after?.product_id;
  const suggestedDuplicate = typeof duplicate === "string" ? duplicate : null;
  const editable = submission.status === "ready";
  const decidable = ["ready", "pending"].includes(submission.status);
  const approvable =
    !!brand &&
    !!productName.trim() &&
    tokens.length > 0 &&
    !tokens.some(
      (t) =>
        t.resolution === "pending" ||
        (t.resolution === "matched" && !t.ingredient_id),
    );
  return (
    <>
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
              <a href={p.url} target="_blank" rel="noreferrer">
                <Image
                  unoptimized
                  width={480}
                  height={320}
                  src={p.url ?? ""}
                  alt={
                    p.sort_order === 0
                      ? "Front photo"
                      : "Ingredient label photo"
                  }
                />
              </a>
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
                onChange={setBrand}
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
              onChange={(event) => setProductName(event.target.value)}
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
              onChange={(event) => setBarcode(event.target.value)}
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
              tokenMutation.run(
                () =>
                  callRpc("rematch_submission_tokens", {
                    p_submission_id: submission.id,
                  }),
              )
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
                          draggable={!reordering}
                          aria-label={`Drag ${token.raw_text} to reorder`}
                          title="Drag to reorder, or use arrow keys"
                          disabled={reordering}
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
                          disabled={index === 0 || reordering}
                          onClick={() =>
                            reorder(shiftToken(tokenIds, token.id, -1))
                          }
                        >
                          ↑
                        </button>
                        <button
                          type="button"
                          aria-label={`Move ${token.raw_text} down`}
                          disabled={index === tokens.length - 1 || reordering}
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
                          onSaved={() => forget(token.id)}
                        />
                      ) : (
                        ingredientDisplayName(token.raw_text)
                      )}
                    </td>
                    <td>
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
                          <button
                            type="button"
                            onClick={() => setDrawer(ingredient.id)}
                          >
                            AI Draft / Verify →
                          </button>
                        )}
                        {editable && (
                          <button
                            type="button"
                            className="danger"
                            aria-label={`Delete ${token.raw_text}`}
                            disabled={tokenMutation.pending || reordering}
                            onClick={() =>
                              tokenMutation.run(
                                () =>
                                  callRpc("delete_submission_token", {
                                    p_submission_id: submission.id,
                                    p_position: token.position,
                                  }),
                                () => forget(token.id),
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
        {reorderError && (
          <span role="alert" className="feedback error">
            {reorderError}
          </span>
        )}
        {editable && <AddToken submission={submission} data={data} />}
      </section>
      {decidable && (
        <div className="row">
          {editable && (
            <button
              className="primary"
              disabled={mutation.pending || reordering || !approvable}
              onClick={() =>
                mutation.run(() =>
                  callRpc("approve_submission", {
                    p_id: submission.id,
                    ...brandPayload(brand),
                    p_product_name: productName,
                    p_barcode: barcode,
                    p_tokens: tokens.map((t) => ({
                      position: t.position,
                      resolution: t.resolution,
                      ingredient_id:
                        t.resolution === "matched" ? t.ingredient_id : null,
                      is_optional: t.evidence?.is_optional ?? false,
                    })),
                  }),
                )
              }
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
      {mutation.feedback}
      {decidable && rejecting && (
        <RejectPanel
          submission={submission}
          data={data}
          suggestedDuplicate={suggestedDuplicate}
        />
      )}
      <h2>Activity</h2>
      <ActivityTimeline data={data} entityId={submission.id} />
      {drawer && (
        <IngredientDrawer
          id={drawer}
          data={data}
          onClose={() => setDrawer(null)}
        />
      )}
    </>
  );
}
type Mutation = ReturnType<typeof useMutation>;
function FailedJob({
  submission,
  job,
  mutation,
}: {
  submission: Submission;
  job: Job;
  mutation: Mutation;
}) {
  const [rejecting, setRejecting] = useState(false);
  return (
    <li>
      <div className="row">
        <Link href={`/submissions?id=${submission.id}`}>
          {submission.brand_name} · {submission.product_name}
        </Link>
        <small>
          {job.attempts} attempt{job.attempts === 1 ? "" : "s"}
        </small>
      </div>
      <p className="error">{job.last_error ?? "Maximum attempts reached"}</p>
      <div className="row">
        <button
          disabled={mutation.pending}
          onClick={() =>
            mutation.run(() =>
              callRpc("retry_submission_job", { p_id: submission.id }),
            )
          }
        >
          Retry
        </button>
        <button
          className="primary"
          disabled={mutation.pending}
          onClick={() => mutation.run(() => retryAndRunWorker(submission.id))}
        >
          Retry & Run Now
        </button>
        <button
          aria-expanded={rejecting}
          onClick={() => setRejecting(!rejecting)}
        >
          Reject
        </button>
      </div>
      {rejecting && (
        <RpcForm
          name="decide_submission"
          params={{ p_id: submission.id, p_status: "rejected" }}
          fields={[
            { name: "p_reason", label: "Rejection reason", required: true },
          ]}
          label="Reject submission"
        />
      )}
    </li>
  );
}
function FailedJobs({
  data,
  mutation,
}: {
  data: Snapshot;
  mutation: Mutation;
}) {
  const failed = failedSubmissions(data);
  if (!failed.length) return null;
  return (
    <details className="alert">
      <summary>
        {failed.length} failed job{failed.length === 1 ? "" : "s"} need
        {failed.length === 1 ? "s" : ""} attention
      </summary>
      <ul>
        {failed.map(({ submission, job }) => (
          <FailedJob
            key={submission.id}
            submission={submission}
            job={job}
            mutation={mutation}
          />
        ))}
      </ul>
    </details>
  );
}

function ProcessingJobs({ data }: { data: Snapshot }) {
  const router = useRouter();
  const processing = processingSubmissions(data);
  if (!processing.length) return null;
  return (
    <details className="alert" open>
      <summary>
        {processing.length} job{processing.length === 1 ? "" : "s"} queued or
        running
      </summary>
      <ul>
        {processing.map(({ submission, job, status }) => (
          <li key={submission.id}>
            <div className="row">
              <Link href={"/submissions?id=" + submission.id}>
                {submission.brand_name} · {submission.product_name}
              </Link>
              <span className="chip">{status}</span>
              <small>
                {job.attempts} attempt{job.attempts === 1 ? "" : "s"}
              </small>
            </div>
          </li>
        ))}
      </ul>
      <button onClick={() => router.refresh()}>Refresh</button>
    </details>
  );
}
function SubmissionTable({ rows }: { rows: Submission[] }) {
  if (!rows.length) return <p className="empty">You’re all caught up here.</p>;
  return (
    <table>
      <thead>
        <tr>
          <th>Product</th>
          <th>Submitted brand</th>
          <th>Received</th>
          <th>Status</th>
          <th>Action</th>
        </tr>
      </thead>
      <tbody>
        {rows.map((s) => (
          <tr key={s.id}>
            <td>
              <Link href={`/submissions?id=${s.id}`}>{s.product_name}</Link>
            </td>
            <td>{s.brand_name}</td>
            <td>{new Date(s.created_at).toLocaleString()}</td>
            <td>
              <span className="chip">{s.status}</span>
            </td>
            <td>
              <Link href={`/submissions?id=${s.id}`}>Review →</Link>
            </td>
          </tr>
        ))}
      </tbody>
    </table>
  );
}
export function SubmissionsWorkspace({
  data,
  id,
}: {
  data: Snapshot;
  id?: string;
}) {
  const [view, setView] = useState<"review" | "history">("review");
  const [historyStatus, setHistoryStatus] = useState<HistoryStatus>("approved");
  const worker = useMutation();
  const selected = data.submissions.find((s) => s.id === id);
  if (selected)
    return (
      <SubmissionReview key={selected.id} submission={selected} data={data} />
    );
  const ready = submissionRows(data, "ready");
  return (
    <>
      <header className="toolbar">
        <div>
          <span className="eyebrow">COMMUNITY SUBMISSIONS</span>
          <h1>A thoughtful second look.</h1>
          <p className="lede">
            Review labels, resolve ingredients, and welcome products into
            Glowly.
          </p>
        </div>
        <div className="stack">
          <RpcButton name="rematch_open_submissions" params={{}}>
            Re-match all open
          </RpcButton>
          <button
            disabled={worker.pending}
            onClick={() => worker.run(runWorker)}
          >
            {worker.pending ? "Dispatching…" : "Run worker now"}
          </button>
          {worker.feedback}
        </div>
      </header>
      <div className="tabs">
        <button
          className={view === "review" ? "active" : ""}
          onClick={() => setView("review")}
        >
          To Review <span className="chip">{ready.length}</span>
        </button>
        <button
          className={view === "history" ? "active" : ""}
          onClick={() => setView("history")}
        >
          History
        </button>
      </div>
      {view === "review" ? (
        <>
          <FailedJobs data={data} mutation={worker} />
          <ProcessingJobs data={data} />
          <SubmissionTable rows={ready} />
        </>
      ) : (
        <>
          <div className="row" role="group" aria-label="History status">
            {historyStatuses.map((status) => (
              <button
                key={status}
                aria-pressed={status === historyStatus}
                className={status === historyStatus ? "primary" : ""}
                onClick={() => setHistoryStatus(status)}
              >
                {status[0].toUpperCase() + status.slice(1)}{" "}
                <span className="chip">
                  {submissionRows(data, status).length}
                </span>
              </button>
            ))}
          </div>
          <SubmissionTable rows={submissionRows(data, historyStatus)} />
        </>
      )}
    </>
  );
}
