"use client";
import type { DraftDetailData } from "@/lib/shared/detail-data";
import { ingredientDisplayName } from "@/lib/shared/workspace";
import { useState } from "react";
import { callRpc } from "@/app/actions";
import type { Draft, ProposalItem } from "@/lib/shared/types";
import {
  blankProposalItem,
  describeProposalItem,
  draftItemPayload,
  isProposalKind,
  isQuickFactItem,
  optionLabel,
  orderDraftEntries,
  optionValue,
  proposalFields,
  proposalKindLabels,
  proposalKinds,
  type ProposalField,
  type ProposalKind,
} from "@/lib/shared/catalog";
import { IngredientPicker } from "./IngredientPicker";
import { RpcForm, useMutation } from "./mutations";

function FieldInput({
  field,
  value,
  onChange,
  data,
  ingredientId,
}: {
  field: ProposalField;
  value: string;
  onChange: (value: string) => void;
  data: Omit<DraftDetailData, "ingredient_drafts">;
  ingredientId: string;
}) {
  const label = `${field.label}${field.required ? "" : " (optional)"}`;
  if (field.input === "ingredient")
    return (
      <div>
        <label>{label}</label>
        <IngredientPicker
          data={data}
          value={value || null}
          onChange={(id) => onChange(id ?? "")}
          exclude={ingredientId}
          eligible={(i) => !!i.verified_at}
          label="Search verified ingredients…"
        />
      </div>
    );
  return (
    <label>
      {label}
      {field.input === "select" || field.input === "function" ? (
        <select
          aria-label={field.label}
          value={value}
          onChange={(e) => onChange(e.target.value)}
        >
          {field.input === "function" ? (
            <>
              <option value="">Choose a function…</option>
              {data.functions.map((f) => (
                <option key={f.id} value={f.code}>
                  {f.label}
                </option>
              ))}
            </>
          ) : (
            field.options?.map((o) => (
              <option key={optionValue(o)} value={optionValue(o)}>
                {optionLabel(o)}
              </option>
            ))
          )}
        </select>
      ) : field.input === "textarea" ? (
        <textarea
          aria-label={field.label}
          value={value}
          onChange={(e) => onChange(e.target.value)}
        />
      ) : (
        <input
          aria-label={field.label}
          type={field.input}
          min={field.input === "number" ? 0 : undefined}
          value={value}
          onChange={(e) => onChange(e.target.value)}
        />
      )}
    </label>
  );
}
export function DraftEditor({
  draft,
  data,
}: {
  draft: Draft;
  data: Omit<DraftDetailData, "ingredient_drafts">;
}) {
  const [entries, setEntries] = useState(() =>
    draft.proposal.map((item, key) => ({ key, item })),
  );
  const [nextKey, setNextKey] = useState(draft.proposal.length);
  const [newKind, setNewKind] = useState<ProposalKind>("profile");
  const mutation = useMutation();
  const payloads = entries.map((entry) =>
    draftItemPayload(entry.item, data, draft.ingredient_id),
  );
  const accepted = payloads.filter(
    (p): p is ProposalItem => typeof p !== "string",
  );
  const edit = (key: number, field: string, value: string) =>
    setEntries(
      entries.map((entry) =>
        entry.key === key
          ? { key, item: { ...entry.item, [field]: value } }
          : entry,
      ),
    );
  return (
    <section className="panel">
      <h3>
        {ingredientDisplayName(
          data.ingredients.find((i) => i.id === draft.ingredient_id)
            ?.inci_name ?? "",
        )}{" "}
        · Pending draft
      </h3>
      <p className="muted">
        Add, edit, or remove proposed items. Publishing applies only these
        accepted items. Source URLs are optional.
      </p>
      {orderDraftEntries(
        entries.map((entry, index) => ({ ...entry, index })),
      ).map((entry) => {
        const index = entry.index;
        const { item } = entry;
        const problem = payloads[index];
        return (
          <div className="draft-item" key={entry.key}>
            <div className="row">
              <span className="chip">
                {item.kind === "profile" || isQuickFactItem(item)
                  ? "Overview · "
                  : ""}
                {describeProposalItem(item, data)}
              </span>
              <button
                onClick={() =>
                  setEntries(entries.filter((e) => e.key !== entry.key))
                }
              >
                Remove item
              </button>
            </div>
            {isProposalKind(item.kind) ? (
              <div className="grid">
                {proposalFields[item.kind].map((field) => (
                  <FieldInput
                    key={field.key}
                    field={field}
                    value={String(item[field.key] ?? "")}
                    onChange={(value) => edit(entry.key, field.key, value)}
                    data={data}
                    ingredientId={draft.ingredient_id}
                  />
                ))}
                <label>
                  Source URL (optional)
                  <input
                    aria-label="Source URL"
                    type="url"
                    value={String(item.source_url ?? "")}
                    onChange={(e) =>
                      edit(entry.key, "source_url", e.target.value)
                    }
                  />
                </label>
              </div>
            ) : (
              <pre>{JSON.stringify(item, null, 2)}</pre>
            )}
            {typeof problem === "string" && (
              <small className="error" role="alert">
                {problem}
              </small>
            )}
          </div>
        );
      })}
      <div className="row">
        <label>
          New item category
          <select
            value={newKind}
            onChange={(e) => setNewKind(e.target.value as ProposalKind)}
          >
            {proposalKinds.map((kind) => (
              <option key={kind} value={kind}>
                {proposalKindLabels[kind]}
              </option>
            ))}
          </select>
        </label>
        <button
          onClick={() => {
            setEntries([
              ...entries,
              { key: nextKey, item: blankProposalItem(newKind) },
            ]);
            setNextKey(nextKey + 1);
          }}
        >
          + Add item
        </button>
        <button
          onClick={() => {
            setEntries([
              ...entries,
              {
                key: nextKey,
                item: { ...blankProposalItem("note"), note_kind: "quick_fact" },
              },
            ]);
            setNextKey(nextKey + 1);
          }}
        >
          + Add quick fact
        </button>
      </div>
      <button
        className="primary"
        disabled={
          mutation.pending ||
          !entries.length ||
          accepted.length !== entries.length
        }
        onClick={() =>
          mutation.run(() =>
            callRpc("publish_ingredient_draft", {
              p_id: draft.id,
              p_items: accepted,
            }),
          )
        }
      >
        Publish accepted items
      </button>
      {mutation.feedback}
      <details>
        <summary>Discard this draft</summary>
        <RpcForm
          name="discard_ingredient_draft"
          params={{ p_id: draft.id }}
          fields={[{ name: "p_reason", label: "Reason", required: true }]}
          label="Discard draft"
        />
      </details>
    </section>
  );
}
