"use client";
import { useState } from "react";
import type { Ingredient, Snapshot } from "@/lib/shared/types";
import { callRpc } from "@/app/actions";
import { RpcButton, RpcForm, useMutation, type Field } from "./mutations";
import {
  IngredientDrawer,
  IngredientReferences,
  MergeIngredient,
  VerifyIngredient,
} from "./IngredientDrawer";
import { ActivityTimeline } from "./ActivityTimeline";

function Assignments({
  ingredient,
  data,
  kind,
}: {
  ingredient: Ingredient;
  data: Snapshot;
  kind: "tags" | "functions";
}) {
  const assigned =
    kind === "tags"
      ? data.ingredient_tags
          .filter((a) => a.ingredient_id === ingredient.id)
          .map((a) => a.tag_id)
      : data.ingredient_functions
          .filter((a) => a.ingredient_id === ingredient.id)
          .map((a) => a.function_id);
  const [ids, setIds] = useState(assigned);
  const mutation = useMutation();
  return (
    <section className="panel">
      <h3>{kind === "tags" ? "Tags" : "Functions"}</h3>
      <form
        className="stack"
        onSubmit={(e) => {
          e.preventDefault();
          const source = String(new FormData(e.currentTarget).get("source"));
          mutation.run(() =>
            callRpc(
              kind === "tags"
                ? "set_ingredient_tags"
                : "set_ingredient_functions",
              {
                p_ingredient_id: ingredient.id,
                [kind === "tags" ? "p_tag_ids" : "p_function_ids"]: ids,
                p_source_url: source,
              },
            ),
          );
        }}
      >
        <div className="grid">
          {data[kind].map((row) => (
            <label className="check" key={row.id}>
              <input
                type="checkbox"
                checked={ids.includes(row.id)}
                onChange={(e) =>
                  setIds(
                    e.target.checked
                      ? [...ids, row.id]
                      : ids.filter((id) => id !== row.id),
                  )
                }
              />
              {row.label}
              {"type" in row ? ` · ${row.type}` : ""}
            </label>
          ))}
        </div>
        <label>
          Source URL
          <input type="url" name="source" required />
        </label>
        <button disabled={mutation.pending}>Save {kind}</button>
        {mutation.feedback}
      </form>
    </section>
  );
}
export function IngredientEditor({
  ingredient,
  data,
}: {
  ingredient: Ingredient;
  data: Snapshot;
}) {
  const [drawer, setDrawer] = useState(false);
  const profile = data.ingredient_profiles.find(
    (p) => p.ingredient_id === ingredient.id,
  );
  const sourceUrl = (id?: string) =>
    data.sources.find((s) => s.id === id)?.url ?? "";
  const base = { p_ingredient_id: ingredient.id };
  const sourceField = (id?: string): Field => ({
    name: "p_source_url",
    label: "Source URL",
    type: "url",
    required: true,
    value: sourceUrl(id),
  });
  const noteFields = (row?: Snapshot["ingredient_notes"][number]): Field[] => [
    { name: "p_kind", label: "Kind", value: row?.kind, required: true },
    {
      name: "p_body",
      label: "Body",
      type: "textarea",
      value: row?.body,
      required: true,
    },
    {
      name: "p_sort_order",
      label: "Sort order",
      type: "number",
      value: row?.sort_order ?? 0,
      required: true,
    },
    sourceField(row?.source_id),
  ];
  const warningFields = (
    row?: Snapshot["ingredient_warnings"][number],
  ): Field[] => [
    {
      name: "p_kind",
      label: "Kind",
      options: ["time_of_day", "body_area", "interaction", "sun"],
      value: row?.kind,
    },
    {
      name: "p_scope",
      label: "Scope",
      options: ["am", "pm", "eye_area", "lips", "broken_skin"],
      value: row?.scope,
    },
    {
      name: "p_severity",
      label: "Severity",
      options: ["info", "caution", "avoid"],
      value: row?.severity,
    },
    {
      name: "p_message",
      label: "Message",
      type: "textarea",
      value: row?.message,
      required: true,
    },
    sourceField(row?.source_id),
  ];
  const regulationFields = (
    row?: Snapshot["ingredient_regulations"][number],
  ): Field[] => [
    {
      name: "p_authority",
      label: "Authority",
      value: row?.authority,
      required: true,
    },
    {
      name: "p_status",
      label: "Status",
      options: ["allowed", "restricted", "prohibited", "not_listed"],
      value: row?.status,
    },
    { name: "p_annex_ref", label: "Annex reference", value: row?.annex_ref },
    {
      name: "p_max_concentration",
      label: "Maximum concentration",
      value: row?.max_concentration,
    },
    {
      name: "p_conditions",
      label: "Conditions",
      type: "textarea",
      value: row?.conditions,
    },
    sourceField(row?.source_id),
    {
      name: "p_checked_at",
      label: "Checked at",
      type: "date",
      value: row?.checked_at,
      required: true,
    },
  ];
  return (
    <>
      <header className="toolbar">
        <h1>{ingredient.inci_name}</h1>
        <button onClick={() => setDrawer(true)}>AI Draft / Verify →</button>
      </header>
      {ingredient.merged_into_id && (
        <p className="notice">
          Merged into{" "}
          {
            data.ingredients.find((i) => i.id === ingredient.merged_into_id)
              ?.inci_name
          }
          . This record is read-only.
        </p>
      )}
      {!ingredient.merged_into_id && (
        <>
          <div className="grid">
            <section className="panel">
              <h3>Identity</h3>
              <RpcForm
                name="update_ingredient"
                params={{ p_id: ingredient.id }}
                fields={[
                  {
                    name: "p_inci_name",
                    label: "INCI name",
                    value: ingredient.inci_name,
                    required: true,
                  },
                  {
                    name: "p_cosing_ref_no",
                    label: "CosIng reference",
                    value: ingredient.cosing_ref_no,
                  },
                ]}
              />
            </section>
            <VerifyIngredient ingredient={ingredient} />
          </div>
          {ingredient.verified_at && (
            <details className="panel">
              <summary>Switch back to unverified</summary>
              <p>
                Remove the profile first. Existing evidence remains in the
                source history.
              </p>
              <RpcForm
                name="unverify_ingredient"
                params={{ p_id: ingredient.id }}
                fields={[{ name: "p_reason", label: "Reason", required: true }]}
                label="Unverify"
              />
            </details>
          )}
          <section className="panel">
            <h3>Aliases</h3>
            {data.ingredient_aliases
              .filter((a) => a.ingredient_id === ingredient.id)
              .map((a) => (
                <p key={a.id}>
                  {a.alias}{" "}
                  <RpcButton
                    name="remove_ingredient_alias"
                    params={{ p_alias_id: a.id }}
                  >
                    Remove
                  </RpcButton>
                </p>
              ))}
            <RpcForm
              name="add_ingredient_alias"
              params={base}
              fields={[{ name: "p_alias", label: "New alias", required: true }]}
              label="Add alias"
            />
          </section>
          <section className="panel">
            <h3>Profile & rating</h3>
            {ingredient.verified_at ? (
              <>
                <RpcForm
                  name="upsert_ingredient_profile"
                  params={base}
                  fields={[
                    {
                      name: "p_rating",
                      label: "Rating",
                      options: [
                        "wowza",
                        "goodie",
                        "neutral",
                        "ew_ew",
                        "unrated",
                      ],
                      value: profile?.rating ?? "unrated",
                    },
                    {
                      name: "p_summary",
                      label: "Summary",
                      type: "textarea",
                      value: profile?.summary,
                      required: true,
                    },
                    sourceField(profile?.source_id),
                  ]}
                />
                {profile && (
                  <RpcButton name="delete_ingredient_profile" params={base}>
                    Remove profile
                  </RpcButton>
                )}
              </>
            ) : (
              <p className="notice">
                Profile editing is locked until this ingredient is verified with
                an existence source.
              </p>
            )}
          </section>
          <Assignments ingredient={ingredient} data={data} kind="functions" />
          <Assignments ingredient={ingredient} data={data} kind="tags" />
          <section className="panel">
            <h3>Notes</h3>
            {data.ingredient_notes
              .filter((r) => r.ingredient_id === ingredient.id)
              .map((row) => (
                <details key={row.id}>
                  <summary>
                    {row.kind} · {row.body}
                  </summary>
                  <RpcForm
                    name="upsert_ingredient_note"
                    params={{ ...base, p_id: row.id }}
                    fields={noteFields(row)}
                  />
                  <RpcButton
                    name="delete_ingredient_note"
                    params={{ p_id: row.id }}
                  >
                    Delete note
                  </RpcButton>
                </details>
              ))}
            <details>
              <summary>+ Add note</summary>
              <RpcForm
                name="upsert_ingredient_note"
                params={{ ...base, p_id: null }}
                fields={noteFields()}
              />
            </details>
          </section>
          <section className="panel">
            <h3>Warnings</h3>
            {data.ingredient_warnings
              .filter((r) => r.ingredient_id === ingredient.id)
              .map((row) => (
                <details key={row.id}>
                  <summary>
                    {row.severity} · {row.message}
                  </summary>
                  <RpcForm
                    name="upsert_ingredient_warning"
                    params={{ ...base, p_id: row.id }}
                    fields={warningFields(row)}
                  />
                  <RpcButton
                    name="delete_ingredient_warning"
                    params={{ p_id: row.id }}
                  >
                    Delete warning
                  </RpcButton>
                </details>
              ))}
            <details>
              <summary>+ Add warning</summary>
              <RpcForm
                name="upsert_ingredient_warning"
                params={{ ...base, p_id: null }}
                fields={warningFields()}
              />
            </details>
          </section>
          <section className="panel">
            <h3>Regulations</h3>
            {data.ingredient_regulations
              .filter((r) => r.ingredient_id === ingredient.id)
              .map((row) => (
                <details key={row.id}>
                  <summary>
                    {row.authority} · {row.status}
                  </summary>
                  <RpcForm
                    name="upsert_ingredient_regulation"
                    params={{ ...base, p_id: row.id }}
                    fields={regulationFields(row)}
                  />
                  <RpcButton
                    name="delete_ingredient_regulation"
                    params={{ p_id: row.id }}
                  >
                    Delete regulation
                  </RpcButton>
                </details>
              ))}
            <details>
              <summary>+ Add regulation</summary>
              <RpcForm
                name="upsert_ingredient_regulation"
                params={{ ...base, p_id: null }}
                fields={regulationFields()}
              />
            </details>
          </section>
          <section className="panel">
            <h3>Sources</h3>
            {data.ingredient_sources
              .filter((s) => s.ingredient_id === ingredient.id)
              .map((row) => (
                <p key={`${row.source_id}-${row.supports}`}>
                  <a
                    href={sourceUrl(row.source_id)}
                    target="_blank"
                    rel="noreferrer"
                  >
                    {sourceUrl(row.source_id)}
                  </a>{" "}
                  · {row.supports}{" "}
                  <RpcButton
                    name="remove_ingredient_source"
                    params={{
                      ...base,
                      p_source_id: row.source_id,
                      p_supports: row.supports,
                    }}
                  >
                    Remove
                  </RpcButton>
                </p>
              ))}
            <RpcForm
              name="add_ingredient_source"
              params={base}
              fields={[
                { name: "p_url", label: "URL", type: "url", required: true },
                { name: "p_title", label: "Title" },
                {
                  name: "p_supports",
                  label: "Supports",
                  options: ["existence", "function", "regulation", "rating"],
                },
              ]}
              label="Add source"
            />
          </section>
          <MergeIngredient ingredient={ingredient} data={data} />
        </>
      )}
      <IngredientReferences ingredient={ingredient} data={data} />
      <section className="panel">
        <h2>Activity</h2>
        <ActivityTimeline data={data} entityId={ingredient.id} />
      </section>
      {drawer && (
        <IngredientDrawer
          id={ingredient.id}
          data={data}
          onClose={() => setDrawer(false)}
        />
      )}
    </>
  );
}
