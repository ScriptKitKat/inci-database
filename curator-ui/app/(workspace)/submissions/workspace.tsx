"use client";
import Link from "next/link";
import Image from "next/image";
import { useState } from "react";
import type { BrandChoice, Snapshot, Submission } from "@/lib/shared/types";
import { brandPayload, submissionRows } from "@/lib/shared/workspace";
import { callRpc } from "@/app/actions";
import { BrandPicker } from "@/components/BrandPicker";
import { IngredientPicker } from "@/components/IngredientPicker";
import { IngredientDrawer } from "@/components/IngredientDrawer";
import { ActivityTimeline } from "@/components/ActivityTimeline";
import { RpcButton, RpcForm, useMutation } from "@/components/mutations";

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
  const [tokens, setTokens] = useState(
    data.submission_tokens
      .filter((t) => t.submission_id === submission.id)
      .sort((a, b) => a.position - b.position)
      .map((t) => ({
        ...t,
        ingredient_id: t.ingredient_id ?? t.suggested_ingredient_id,
        resolution:
          t.resolution === "pending" &&
          (t.ingredient_id || t.suggested_ingredient_id)
            ? "matched"
            : t.resolution,
      })),
  );
  const [productName, setProductName] = useState(submission.product_name);
  const [barcode, setBarcode] = useState(data.products.find((p) => p.id === submission.product_id)?.barcode ?? "");
  const [drawer, setDrawer] = useState<string | null>(null);
  const [duplicateId, setDuplicateId] = useState("");
  const [duplicateQuery, setDuplicateQuery] = useState("");
  const mutation = useMutation();
  const duplicate = data.audit_log.find(
    (a) => a.entity_id === submission.id && a.action === "suggest_duplicate",
  )?.after?.product_id;
  const editable = submission.status === "ready";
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
      {duplicate && (
        <p className="notice">
          The worker suggested a duplicate.{" "}
          <Link href={`/products?id=${String(duplicate)}`}>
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
      <form
        onSubmit={(e) => {
          e.preventDefault();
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
          );
        }}
      >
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
          <p className="muted">
            Link a match, create a new unverified ingredient, or exclude junk.
            Open a linked ingredient to verify or draft.
          </p>
          <div className="table-scroll">
            <table>
              <thead>
                <tr>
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
                    <tr key={token.position}>
                      <td>
                        {index + 1}. {token.raw_text}
                      </td>
                      <td>
                        <select
                          aria-label={`Resolution for ${token.raw_text}`}
                          value={token.resolution}
                          disabled={!editable}
                          onChange={(e) =>
                            setTokens(
                              tokens.map((t, i) =>
                                i === index
                                  ? {
                                      ...t,
                                      resolution: e.target.value,
                                      ingredient_id:
                                        e.target.value === "matched"
                                          ? t.ingredient_id
                                          : null,
                                    }
                                  : t,
                              ),
                            )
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
                            setTokens(
                              tokens.map((t, i) =>
                                i === index
                                  ? {
                                      ...t,
                                      ingredient_id: id,
                                      resolution: id ? "matched" : "pending",
                                    }
                                  : t,
                              ),
                            )
                          }
                        />
                      </td>
                      <td>
                        {ingredient && (
                          <button
                            type="button"
                            onClick={() => setDrawer(ingredient.id)}
                          >
                            AI Draft / Verify →
                          </button>
                        )}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </section>
        {editable && (
          <button
            className="primary"
            disabled={
              mutation.pending ||
              !brand ||
              !tokens.length ||
              tokens.some(
                (t) =>
                  t.resolution === "pending" ||
                  (t.resolution === "matched" && !t.ingredient_id),
              )
            }
          >
            Approve submission
          </button>
        )}
        {mutation.feedback}
      </form>
      {["ready", "pending"].includes(submission.status) && (
        <div className="grid">
          <section className="panel">
            <h3>Reject</h3>
            <RpcForm
              name="decide_submission"
              params={{ p_id: submission.id, p_status: "rejected" }}
              fields={[
                { name: "p_reason", label: "Rejection reason", required: true },
              ]}
              label="Reject submission"
            />
          </section>
          <section className="panel">
            <h3>Mark duplicate</h3>
            <input
              aria-label="Search duplicate product"
              placeholder="Search existing products…"
              value={duplicateQuery}
              onChange={(e) => setDuplicateQuery(e.target.value)}
            />
            <div className="stack">
              {data.products
                .filter((p) =>
                  p.name.toLowerCase().includes(duplicateQuery.toLowerCase()),
                )
                .slice(0, 12)
                .map((p) => (
                  <label className="check" key={p.id}>
                    <input
                      type="radio"
                      name="duplicate"
                      checked={duplicateId === p.id}
                      onChange={() => setDuplicateId(p.id)}
                    />
                    {data.brands.find((b) => b.id === p.brand_id)?.name} ·{" "}
                    {p.name}
                  </label>
                ))}
            </div>
            {duplicateId && (
              <RpcButton
                name="decide_submission"
                params={{
                  p_id: submission.id,
                  p_status: "duplicate",
                  p_product_id: duplicateId,
                }}
              >
                Mark Duplicate
              </RpcButton>
            )}
          </section>
        </div>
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
export function SubmissionsWorkspace({
  data,
  id,
}: {
  data: Snapshot;
  id?: string;
}) {
  const [tab, setTab] = useState("ready");
  const selected = data.submissions.find((s) => s.id === id);
  if (selected)
    return (
      <SubmissionReview key={selected.id} submission={selected} data={data} />
    );
  const tabs = [
    ["ready", "Ready"],
    ["pending", "Pending"],
    ["failed", "Failed Jobs"],
    ["approved", "Approved"],
    ["rejected", "Rejected"],
    ["duplicate", "Duplicate"],
  ];
  const rows = submissionRows(data, tab);
  return (
    <>
      <span className="eyebrow">COMMUNITY SUBMISSIONS</span>
      <h1>A thoughtful second look.</h1>
      <p className="lede">
        Review labels, resolve ingredients, and welcome products into Glowly.
      </p>
      <div className="tabs">
        {tabs.map(([key, label]) => (
          <button
            className={key === tab ? "active" : ""}
            key={key}
            onClick={() => setTab(key)}
          >
            {label}{" "}
            <span className="chip">{submissionRows(data, key).length}</span>
          </button>
        ))}
      </div>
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
          {rows
            .sort((a, b) => a.created_at.localeCompare(b.created_at))
            .map((s) => (
              <tr key={s.id}>
                <td>
                  <Link href={`/submissions?id=${s.id}`}>{s.product_name}</Link>
                </td>
                <td>{s.brand_name}</td>
                <td>{new Date(s.created_at).toLocaleString()}</td>
                <td>
                  <span className="chip">{s.status}</span>
                  {tab === "failed" && (
                    <p className="error">
                      {data.submission_jobs.find(
                        (j) => j.submission_id === s.id,
                      )?.last_error ?? "Maximum attempts reached"}
                    </p>
                  )}
                </td>
                <td>
                  {tab === "failed" ? (
                    <RpcButton
                      name="retry_submission_job"
                      params={{ p_id: s.id }}
                    >
                      Retry
                    </RpcButton>
                  ) : (
                    <Link href={`/submissions?id=${s.id}`}>Review →</Link>
                  )}
                </td>
              </tr>
            ))}
        </tbody>
      </table>
      {!rows.length && <p className="empty">You’re all caught up here.</p>}
    </>
  );
}
