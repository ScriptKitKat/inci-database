"use client";
import { ingredientDisplayName } from "@/lib/shared/workspace";
import Link from "next/link";
import { useState } from "react";
import { runDrafts, suggestVocabulary, callRpc } from "@/app/actions";
import type { Snapshot } from "@/lib/shared/types";
import { instantAllowed } from "@/lib/shared/workspace";
import {
  describeProposalItem,
  draftSections,
  tagTypes,
  type DraftSection,
} from "@/lib/shared/catalog";
import { DraftSectionPicker } from "@/components/DraftSectionPicker";
import { DraftEditor } from "@/components/DraftEditor";
import { RpcForm, useMutation } from "@/components/mutations";
function Vocabularies({ data }: { data: Snapshot }) {
  const [suggestions, setSuggestions] = useState<
    {
      kind: string;
      type?: string;
      label: string;
      code?: string;
      description?: string;
    }[]
  >([]);
  const mutation = useMutation();
  return (
    <>
      <div className="toolbar">
        <h2>Tags & Functions</h2>
        <button
          disabled={mutation.pending}
          onClick={() =>
            mutation.run(suggestVocabulary, (value) =>
              setSuggestions(
                (value as { suggestions: typeof suggestions }).suggestions,
              ),
            )
          }
        >
          AI Suggest Tags & Functions
        </button>
      </div>
      {mutation.feedback}
      {suggestions.map((s, index) => (
        <section className="panel" key={index}>
          <p>
            {s.kind} · {s.type ?? s.code} · {s.label}
          </p>
          <button
            onClick={() =>
              mutation.run(
                () =>
                  callRpc(
                    s.kind === "tag" ? "upsert_tag" : "upsert_function",
                    s.kind === "tag"
                      ? { p_type: s.type, p_label: s.label }
                      : {
                          p_code: s.code,
                          p_label: s.label,
                          p_description: s.description ?? null,
                        },
                  ),
                () => setSuggestions(suggestions.filter((_, i) => i !== index)),
              )
            }
          >
            Accept addition
          </button>
          <button
            onClick={() =>
              setSuggestions(suggestions.filter((_, i) => i !== index))
            }
          >
            Dismiss
          </button>
        </section>
      ))}
      <div className="grid">
        <section className="panel">
          <h3>Tags</h3>
          {tagTypes.map((type) => (
            <div className="record" key={type}>
              <h4>{type.replaceAll("_", " ")}</h4>
              {data.tags
                .filter((tag) => tag.type === type)
                .map((tag) => (
                  <details key={tag.id}>
                    <summary>
                      {tag.label}{" "}
                      <span className="chip">
                        {
                          data.ingredient_tags.filter(
                            (a) => a.tag_id === tag.id,
                          ).length
                        }{" "}
                        uses
                      </span>
                    </summary>
                    <RpcForm
                      name="rename_tag"
                      params={{ p_id: tag.id }}
                      fields={[
                        {
                          name: "p_label",
                          label: "Label",
                          value: tag.label,
                          required: true,
                        },
                      ]}
                    />
                  </details>
                ))}
              {!data.tags.some((tag) => tag.type === type) && (
                <small>No {type.replaceAll("_", " ")} tags yet.</small>
              )}
            </div>
          ))}
          <details>
            <summary>+ Add tag</summary>
            <RpcForm
              name="upsert_tag"
              fields={[
                {
                  name: "p_type",
                  label: "Type",
                  options: tagTypes,
                },
                { name: "p_label", label: "Label", required: true },
              ]}
            />
          </details>
        </section>
        <section className="panel">
          <h3>Functions</h3>
          {data.functions.map((f) => (
            <details key={f.id}>
              <summary>
                {f.label}{" "}
                <span className="chip">
                  {
                    data.ingredient_functions.filter(
                      (a) => a.function_id === f.id,
                    ).length
                  }{" "}
                  uses
                </span>
              </summary>
              <p>
                {f.code} · {f.description}
              </p>
              <RpcForm
                name="rename_function"
                params={{ p_id: f.id }}
                fields={[
                  {
                    name: "p_label",
                    label: "Label",
                    value: f.label,
                    required: true,
                  },
                ]}
              />
            </details>
          ))}
          <details>
            <summary>+ Add function</summary>
            <RpcForm
              name="upsert_function"
              fields={[
                { name: "p_code", label: "Code", required: true },
                { name: "p_label", label: "Label", required: true },
                { name: "p_description", label: "Description" },
              ]}
            />
          </details>
        </section>
      </div>
    </>
  );
}
export function DraftsWorkspace({ data, id }: { data: Snapshot; id?: string }) {
  const [tab, setTab] = useState("drafts");
  const [selected, setSelected] = useState<string[]>([]);
  const [limit, setLimit] = useState(25);
  const [sections, setSections] = useState<DraftSection[]>([...draftSections]);
  const mutation = useMutation();
  const pending = data.ingredient_drafts
    .filter((d) => d.status === "pending")
    .sort((a, b) => a.created_at.localeCompare(b.created_at));
  const selectedDraft = pending.find((draft) => draft.id === id);
  if (selectedDraft)
    return (
      <>
        <p>
          <Link href="/ai-drafts">← Back to AI Drafts</Link>
        </p>
        <span className="eyebrow">HUMAN JUDGMENT, AI ASSISTANCE</span>
        <h1>
          {ingredientDisplayName(
            data.ingredients.find((i) => i.id === selectedDraft.ingredient_id)
              ?.inci_name ?? "Draft",
          )}
        </h1>
        <DraftEditor draft={selectedDraft} data={data} />
      </>
    );
  const rated = new Set(
    data.ingredient_profiles
      .filter((p) => p.rating !== "unrated")
      .map((p) => p.ingredient_id),
  );
  const eligible = data.ingredients.filter(
    (i) =>
      i.verified_at &&
      !i.merged_into_id &&
      !rated.has(i.id) &&
      !pending.some((d) => d.ingredient_id === i.id),
  );
  return (
    <>
      <span className="eyebrow">HUMAN JUDGMENT, AI ASSISTANCE</span>
      <h1>AI Drafts</h1>
      <p className="notice">
        Drafts are on-demand only. Nothing drafts automatically, and every
        proposal needs curator approval.
      </p>
      <div className="tabs">
        <button
          className={tab === "drafts" ? "active" : ""}
          onClick={() => setTab("drafts")}
        >
          Pending Drafts & Run ({pending.length})
        </button>
        <button
          className={tab === "vocabulary" ? "active" : ""}
          onClick={() => setTab("vocabulary")}
        >
          Tags & Functions
        </button>
      </div>
      {tab === "vocabulary" ? (
        <Vocabularies data={data} />
      ) : (
        <>
          {pending.length ? (
            <table>
              <thead>
                <tr>
                  <th>Ingredient</th>
                  <th>Proposal</th>
                  <th>Created</th>
                  <th>Action</th>
                </tr>
              </thead>
              <tbody>
                {pending.map((draft) => {
                  const name =
                    data.ingredients.find((i) => i.id === draft.ingredient_id)
                      ?.inci_name ?? "Unknown ingredient";
                  const preview = draft.proposal
                    .slice(0, 3)
                    .map((item) => describeProposalItem(item, data))
                    .join(" · ");
                  return (
                    <tr key={draft.id}>
                      <td>
                        <Link href={"/ai-drafts?id=" + draft.id}>
                          {ingredientDisplayName(name)}
                        </Link>
                      </td>
                      <td>
                        {draft.proposal.length} item
                        {draft.proposal.length === 1 ? "" : "s"}
                        {preview ? " · " + preview : ""}
                      </td>
                      <td>{new Date(draft.created_at).toLocaleString()}</td>
                      <td>
                        <Link href={"/ai-drafts?id=" + draft.id}>
                          Review →
                        </Link>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          ) : (
            <p className="empty">No drafts waiting for review.</p>
          )}
          <section className="panel">
            <h2>Unrated Verified Ingredients</h2>
            <p>
              Select ingredients for an instant draft or a background batch.
              With no selection, a background batch uses the top N by usage.
            </p>
            <DraftSectionPicker
              value={sections}
              onChange={setSections}
              data={data}
              ingredientId={selected.length === 1 ? selected[0] : undefined}
            />
            <div className="toolbar">
              <div className="row">
                <button
                  disabled={
                    !instantAllowed(selected) ||
                    mutation.pending ||
                    sections.length === 0
                  }
                  onClick={() =>
                    mutation.run(() =>
                      runDrafts(selected, false, undefined, sections),
                    )
                  }
                >
                  Run Instant Draft (1–5)
                </button>
                <button
                  disabled={mutation.pending || sections.length === 0}
                  onClick={() =>
                    mutation.run(() =>
                      runDrafts(selected, true, limit, sections),
                    )
                  }
                >
                  Run Background Batch
                </button>
              </div>
              <label>
                Top N when none selected
                <input
                  type="number"
                  value={limit}
                  min={1}
                  max={100}
                  onChange={(e) => setLimit(Number(e.target.value))}
                />
              </label>
              <span>{selected.length} selected</span>
            </div>
            {mutation.feedback}
            <table>
              <thead>
                <tr>
                  <th>Select</th>
                  <th>Ingredient</th>
                  <th>Product uses</th>
                </tr>
              </thead>
              <tbody>
                {eligible.map((i) => (
                  <tr key={i.id}>
                    <td>
                      <input
                        type="checkbox"
                        aria-label={`Select ${ingredientDisplayName(i.inci_name)}`}
                        checked={selected.includes(i.id)}
                        onChange={(e) =>
                          setSelected(
                            e.target.checked
                              ? [...selected, i.id]
                              : selected.filter((id) => id !== i.id),
                          )
                        }
                      />
                    </td>
                    <td>
                      <Link href={`/ingredients?id=${i.id}`}>
                        {ingredientDisplayName(i.inci_name)}
                      </Link>
                    </td>
                    <td>
                      {
                        data.product_ingredients.filter(
                          (pi) => pi.ingredient_id === i.id,
                        ).length
                      }
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </section>
        </>
      )}
    </>
  );
}
