"use client";
import { useState } from "react";
import { callRpc } from "@/app/actions";
import type { Draft, ProposalItem, Snapshot } from "@/lib/shared/types";
import { RpcForm, useMutation } from "./mutations";
const enums: Record<string, string[]> = {
  rating: ["wowza", "goodie", "neutral", "ew_ew", "unrated"],
  type: ["benefit", "concern", "allergen", "skin_type"],
  warning_kind: ["time_of_day", "body_area", "interaction", "sun"],
  scope: ["am", "pm", "eye_area", "lips", "broken_skin"],
  severity: ["info", "caution", "avoid"],
  status: ["allowed", "restricted", "prohibited", "not_listed"],
};
export function DraftEditor({ draft, data }: { draft: Draft; data: Snapshot }) {
  const [items, setItems] = useState(draft.proposal);
  const mutation = useMutation();
  const edit = (index: number, key: string, value: string) =>
    setItems(
      items.map((item, i) => (i === index ? { ...item, [key]: value } : item)),
    );
  return (
    <section className="panel">
      <h3>
        {data.ingredients.find((i) => i.id === draft.ingredient_id)?.inci_name}{" "}
        · Pending draft
      </h3>
      <p className="muted">
        Edit or remove proposed items. Publishing applies only these accepted
        items.
      </p>
      {items.map((item, index) => (
        <div className="draft-item" key={index}>
          <div className="row">
            <span className="chip">{item.kind}</span>
            <button
              onClick={() => setItems(items.filter((_, i) => i !== index))}
            >
              Remove item
            </button>
          </div>
          <div className="grid">
            {Object.entries(item)
              .filter(([key]) => key !== "kind")
              .map(([key, value]) => (
                <label key={key}>
                  {key.replaceAll("_", " ")}
                  {key === "code" && item.kind === "function" ? (
                    <select
                      value={String(value ?? "")}
                      onChange={(e) => {
                        const row = data.functions.find(
                          (f) => f.code === e.target.value,
                        );
                        setItems(
                          items.map((it, i) =>
                            i === index && row
                              ? { ...it, code: row.code, label: row.label }
                              : it,
                          ),
                        );
                      }}
                    >
                      {data.functions.map((f) => (
                        <option key={f.id} value={f.code}>
                          {f.label}
                        </option>
                      ))}
                    </select>
                  ) : enums[key] ? (
                    <select
                      value={String(value ?? "")}
                      onChange={(e) => edit(index, key, e.target.value)}
                    >
                      {enums[key].map((v) => (
                        <option key={v}>{v}</option>
                      ))}
                    </select>
                  ) : (
                    <textarea
                      value={value ?? ""}
                      onChange={(e) => edit(index, key, e.target.value)}
                    />
                  )}
                </label>
              ))}
          </div>
        </div>
      ))}
      <button
        className="primary"
        disabled={mutation.pending || !items.length}
        onClick={() =>
          mutation.run(() =>
            callRpc("publish_ingredient_draft", {
              p_id: draft.id,
              p_items: items as ProposalItem[],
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
