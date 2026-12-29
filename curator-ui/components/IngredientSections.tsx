"use client";
import { IngredientRegulations } from "./IngredientRegulations";
import type { IngredientDetailData } from "@/lib/shared/detail-data";
import { ingredientDisplayName } from "@/lib/shared/workspace";
import Link from "next/link";
import { useState, type ComponentProps, type ReactNode } from "react";
import { callRpc } from "@/app/actions";
import type {
  Ingredient,
  Interaction,
  Note,
  Regulation,
  Warning,
} from "@/lib/shared/types";
import {
  interactionKinds,
  noteKinds,
  ratings,
  regulationStatuses,
  scopeOptions,
  severities,
  warningKinds,
} from "@/lib/shared/catalog";
import { IngredientPicker } from "./IngredientPicker";
import { RpcButton, RpcForm, useMutation, type Field } from "./mutations";

type Props = { ingredient: Ingredient; data: IngredientDetailData };

function sourceUrl(data: IngredientDetailData, id: string | null | undefined) {
  return data.sources.find((s) => s.id === id)?.url ?? "";
}
function sourceField(data: IngredientDetailData, id?: string | null): Field {
  return {
    name: "p_source_url",
    label: "Source URL (optional)",
    type: "url",
    value: sourceUrl(data, id),
  };
}
function SourceLink({
  data,
  id,
}: {
  data: IngredientDetailData;
  id: string | null;
}) {
  const url = sourceUrl(data, id);
  return url ? (
    <a href={url} target="_blank" rel="noreferrer">
      Source
    </a>
  ) : null;
}
function AddRecord({
  summary,
  ...form
}: { summary: string } & ComponentProps<typeof RpcForm>) {
  const [round, setRound] = useState(0);
  return (
    <details>
      <summary>{summary}</summary>
      <RpcForm key={round} {...form} onSaved={() => setRound(round + 1)} />
    </details>
  );
}
function Category({
  number,
  title,
  children,
}: {
  number: number;
  title: string;
  children: ReactNode;
}) {
  return (
    <section className="panel">
      <h2>
        {number}. {title}
      </h2>
      {children}
    </section>
  );
}
function Block({ title, children }: { title: string; children: ReactNode }) {
  return (
    <div className="stack record">
      <h3>{title}</h3>
      {children}
    </div>
  );
}

function IdentityForm({ ingredient }: { ingredient: Ingredient }) {
  return (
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
        { name: "p_cas_no", label: "CAS number", value: ingredient.cas_no },
        { name: "p_ec_no", label: "EC number", value: ingredient.ec_no },
      ]}
      label="Save identity"
    />
  );
}
function Aliases({ ingredient, data }: Props) {
  return (
    <>
      {data.ingredient_aliases
        .filter((a) => a.ingredient_id === ingredient.id)
        .map((a) => (
          <div className="row" key={a.id}>
            {a.alias}
            <RpcButton
              name="remove_ingredient_alias"
              params={{ p_alias_id: a.id }}
            >
              Remove
            </RpcButton>
          </div>
        ))}
      <AddRecord
        summary="+ Add alias"
        name="add_ingredient_alias"
        params={{ p_ingredient_id: ingredient.id }}
        fields={[{ name: "p_alias", label: "New alias", required: true }]}
        label="Add alias"
      />
    </>
  );
}
function TagGroup({ ingredient, data, types }: Props & { types: string[] }) {
  const assigned = data.ingredient_tags.filter(
    (a) => a.ingredient_id === ingredient.id,
  );
  const inGroup = (tagId: string) =>
    types.includes(data.tags.find((t) => t.id === tagId)?.type ?? "");
  const [ids, setIds] = useState(
    assigned.filter((a) => inGroup(a.tag_id)).map((a) => a.tag_id),
  );
  const groupSource = assigned.find(
    (a) => inGroup(a.tag_id) && a.source_id,
  )?.source_id;
  const [source, setSource] = useState(sourceUrl(data, groupSource));
  const mutation = useMutation();
  return (
    <form
      className="stack"
      onSubmit={(e) => {
        e.preventDefault();
        mutation.run(() =>
          callRpc("set_ingredient_tags", {
            p_ingredient_id: ingredient.id,
            p_tag_ids: [
              ...assigned
                .filter((a) => !inGroup(a.tag_id))
                .map((a) => a.tag_id),
              ...ids,
            ],
            p_source_url: source.trim() || null,
          }),
        );
      }}
    >
      {types.map((type) => {
        const tags = data.tags.filter((t) => t.type === type);
        return (
          <fieldset key={type} className="stack">
            <legend>{type.replaceAll("_", " ")} tags</legend>
            {tags.length ? (
              <div className="grid">
                {tags.map((tag) => (
                  <label className="check" key={tag.id}>
                    <input
                      type="checkbox"
                      checked={ids.includes(tag.id)}
                      onChange={(e) =>
                        setIds(
                          e.target.checked
                            ? [...ids, tag.id]
                            : ids.filter((id) => id !== tag.id),
                        )
                      }
                    />
                    {tag.label}
                  </label>
                ))}
              </div>
            ) : (
              <small>
                No {type.replaceAll("_", " ")} tags yet.{" "}
                <Link href="/ai-drafts">Add them in Tags & Functions →</Link>
              </small>
            )}
          </fieldset>
        );
      })}
      <label>
        Source URL (optional)
        <input
          type="url"
          value={source}
          onChange={(e) => setSource(e.target.value)}
        />
      </label>
      <div>
        <button disabled={mutation.pending}>Save tags</button>
      </div>
      {mutation.feedback}
    </form>
  );
}
function Functions({ ingredient, data }: Props) {
  const assigned = data.ingredient_functions.filter(
    (a) => a.ingredient_id === ingredient.id,
  );
  const [ids, setIds] = useState(assigned.map((a) => a.function_id));
  const [source, setSource] = useState(
    sourceUrl(data, assigned.find((a) => a.source_id)?.source_id),
  );
  const mutation = useMutation();
  return (
    <form
      className="stack"
      onSubmit={(e) => {
        e.preventDefault();
        mutation.run(() =>
          callRpc("set_ingredient_functions", {
            p_ingredient_id: ingredient.id,
            p_function_ids: ids,
            p_source_url: source.trim() || null,
          }),
        );
      }}
    >
      {data.functions.length ? (
        <div className="grid">
          {data.functions.map((row) => (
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
            </label>
          ))}
        </div>
      ) : (
        <small>
          No functions yet.{" "}
          <Link href="/ai-drafts">Add them in Tags & Functions →</Link>
        </small>
      )}
      <label>
        Source URL (optional)
        <input
          type="url"
          value={source}
          onChange={(e) => setSource(e.target.value)}
        />
      </label>
      <div>
        <button disabled={mutation.pending}>Save functions</button>
      </div>
      {mutation.feedback}
    </form>
  );
}
function ProfileEditor({ ingredient, data }: Props) {
  const profile = data.ingredient_profiles.find(
    (p) => p.ingredient_id === ingredient.id,
  );
  if (!ingredient.verified_at)
    return (
      <p className="notice">
        Profile editing is locked until this ingredient is verified with an
        existence source.
      </p>
    );
  return (
    <>
      <RpcForm
        name="upsert_ingredient_profile"
        params={{ p_ingredient_id: ingredient.id }}
        fields={[
          {
            name: "p_rating",
            label: "Rating",
            options: ratings,
            value: profile?.rating ?? "unrated",
          },
          {
            name: "p_summary",
            label: "Summary",
            type: "textarea",
            value: profile?.summary,
            required: true,
          },
          sourceField(data, profile?.source_id),
        ]}
        label="Save profile"
      />
      {profile && (
        <RpcButton
          name="delete_ingredient_profile"
          params={{ p_ingredient_id: ingredient.id }}
        >
          Remove profile
        </RpcButton>
      )}
    </>
  );
}

function QuickFacts({ ingredient, data }: Props) {
  const rows = data.ingredient_notes
    .filter((r) => r.ingredient_id === ingredient.id && r.kind === "quick_fact")
    .sort((a, b) => a.sort_order - b.sort_order);
  const fields = (row?: Note): Field[] => [
    {
      name: "p_body",
      label: "Quick fact",
      type: "textarea",
      value: row?.body,
      required: true,
    },
    {
      name: "p_sort_order",
      label: "Sort order",
      type: "number",
      value: row?.sort_order ?? rows.length,
      required: true,
    },
    sourceField(data, row?.source_id),
  ];
  const base = { p_ingredient_id: ingredient.id, p_kind: "quick_fact" };
  return (
    <>
      {rows.length ? (
        <ul className="quick-facts">
          {rows.map((row) => (
            <li key={row.id}>
              <details>
                <summary>{row.body}</summary>
                <RpcForm
                  name="upsert_ingredient_note"
                  params={{ ...base, p_id: row.id }}
                  fields={fields(row)}
                />
                <RpcButton
                  name="delete_ingredient_note"
                  params={{ p_id: row.id }}
                >
                  Delete quick fact
                </RpcButton>
              </details>
              <SourceLink data={data} id={row.source_id} />
            </li>
          ))}
        </ul>
      ) : (
        <p className="muted">No quick facts yet.</p>
      )}
      <AddRecord
        summary="+ Add quick fact"
        name="upsert_ingredient_note"
        params={{ ...base, p_id: null }}
        fields={fields()}
      />
    </>
  );
}
function Notes({
  ingredient,
  data,
  kinds,
  includeUnknown = false,
}: Props & { kinds: string[]; includeUnknown?: boolean }) {
  const rows = data.ingredient_notes
    .filter(
      (r) =>
        r.ingredient_id === ingredient.id &&
        r.kind !== "quick_fact" &&
        (kinds.includes(r.kind) ||
          (includeUnknown && !noteKinds.includes(r.kind))),
    )
    .sort((a, b) => a.sort_order - b.sort_order);
  const fields = (row?: Note): Field[] => [
    {
      name: "p_kind",
      label: "Kind",
      options: row && !kinds.includes(row.kind) ? [row.kind, ...kinds] : kinds,
      value: row?.kind,
    },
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
      value: row?.sort_order ?? rows.length,
      required: true,
    },
    sourceField(data, row?.source_id),
  ];
  const base = { p_ingredient_id: ingredient.id };
  return (
    <>
      {rows.map((row) => (
        <details key={row.id}>
          <summary>
            {kinds.length > 1 && `${row.kind.replaceAll("_", " ")} · `}
            {row.body}
          </summary>
          <RpcForm
            name="upsert_ingredient_note"
            params={{ ...base, p_id: row.id }}
            fields={fields(row)}
          />
          <RpcButton name="delete_ingredient_note" params={{ p_id: row.id }}>
            Delete note
          </RpcButton>
        </details>
      ))}
      <AddRecord
        summary="+ Add note"
        name="upsert_ingredient_note"
        params={{ ...base, p_id: null }}
        fields={fields()}
      />
    </>
  );
}
function Warnings({ ingredient, data }: Props) {
  const fields = (row?: Warning): Field[] => [
    { name: "p_kind", label: "Kind", options: warningKinds, value: row?.kind },
    {
      name: "p_scope",
      label: "Scope",
      options: scopeOptions,
      value: row?.scope,
    },
    {
      name: "p_severity",
      label: "Severity",
      options: severities,
      value: row?.severity,
    },
    {
      name: "p_message",
      label: "Message",
      type: "textarea",
      value: row?.message,
      required: true,
    },
    sourceField(data, row?.source_id),
  ];
  const base = { p_ingredient_id: ingredient.id };
  return (
    <>
      {data.ingredient_warnings
        .filter((r) => r.ingredient_id === ingredient.id)
        .map((row) => (
          <details key={row.id}>
            <summary>
              {row.severity} · {row.kind.replaceAll("_", " ")} ·{" "}
              {row.scope?.replaceAll("_", " ") ?? "general"} · {row.message}
            </summary>
            <RpcForm
              name="upsert_ingredient_warning"
              params={{ ...base, p_id: row.id }}
              fields={fields(row)}
            />
            <RpcButton
              name="delete_ingredient_warning"
              params={{ p_id: row.id }}
            >
              Delete warning
            </RpcButton>
          </details>
        ))}
      <AddRecord
        summary="+ Add warning"
        name="upsert_ingredient_warning"
        params={{ ...base, p_id: null }}
        fields={fields()}
      />
    </>
  );
}
function Regulations({ ingredient, data }: Props) {
  const fields = (row?: Regulation): Field[] => [
    {
      name: "p_authority",
      label: "Authority",
      value: row?.authority,
      required: true,
    },
    {
      name: "p_status",
      label: "Status",
      options: regulationStatuses,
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
    {
      name: "p_checked_at",
      label: "Checked at",
      type: "date",
      value: row?.checked_at,
      required: true,
    },
    sourceField(data, row?.source_id),
  ];
  const base = { p_ingredient_id: ingredient.id };
  return (
    <>
      {data.ingredient_regulations
        .filter((r) => r.ingredient_id === ingredient.id)
        .map((row) => (
          <details key={row.id}>
            <summary>
              {row.authority} · {row.status.replaceAll("_", " ")}
              {row.max_concentration && ` · max ${row.max_concentration}`} ·
              checked {row.checked_at}
            </summary>
            <RpcForm
              name="upsert_ingredient_regulation"
              params={{ ...base, p_id: row.id }}
              fields={fields(row)}
            />
            <RpcButton
              name="delete_ingredient_regulation"
              params={{ p_id: row.id }}
            >
              Delete regulation
            </RpcButton>
          </details>
        ))}
      <AddRecord
        summary="+ Add regulation"
        name="upsert_ingredient_regulation"
        params={{ ...base, p_id: null }}
        fields={fields()}
      />
    </>
  );
}
function PairingForm({
  ingredient,
  data,
  row,
  onSaved,
}: Props & { row?: Interaction; onSaved?: () => void }) {
  const [other, setOther] = useState<string | null>(
    row
      ? row.ingredient_a_id === ingredient.id
        ? row.ingredient_b_id
        : row.ingredient_a_id
      : null,
  );
  const [kind, setKind] = useState(row?.kind ?? interactionKinds[0]);
  const [message, setMessage] = useState(row?.message ?? "");
  const [source, setSource] = useState(sourceUrl(data, row?.source_id));
  const mutation = useMutation();
  return (
    <form
      className="stack"
      onSubmit={(e) => {
        e.preventDefault();
        if (other)
          mutation.run(
            () =>
              callRpc("upsert_ingredient_interaction", {
                p_ingredient_a_id: ingredient.id,
                p_ingredient_b_id: other,
                p_kind: kind,
                p_message: message,
                p_source_url: source.trim() || null,
              }),
            onSaved,
          );
      }}
    >
      <div className="grid">
        <div>
          <label>Other ingredient</label>
          <IngredientPicker
            data={data}
            value={other}
            onChange={setOther}
            exclude={ingredient.id}
            disabled={!!row}
            label="Search ingredients…"
          />
        </div>
        <label>
          Pairing kind
          <select value={kind} onChange={(e) => setKind(e.target.value)}>
            {interactionKinds.map((k) => (
              <option key={k} value={k}>
                {k.replaceAll("_", " ")}
              </option>
            ))}
          </select>
        </label>
      </div>
      <label>
        Message
        <textarea
          required
          value={message}
          onChange={(e) => setMessage(e.target.value)}
        />
      </label>
      <label>
        Source URL (optional)
        <input
          type="url"
          value={source}
          onChange={(e) => setSource(e.target.value)}
        />
      </label>
      <div>
        <button className="primary" disabled={!other || mutation.pending}>
          {row ? "Save pairing" : "Add pairing"}
        </button>
      </div>
      {mutation.feedback}
    </form>
  );
}
function Pairings({ ingredient, data }: Props) {
  const [round, setRound] = useState(0);
  const rows = data.ingredient_interactions.filter(
    (r) =>
      r.ingredient_a_id === ingredient.id ||
      r.ingredient_b_id === ingredient.id,
  );
  const name = (row: Interaction) =>
    data.ingredients.find(
      (i) =>
        i.id ===
        (row.ingredient_a_id === ingredient.id
          ? row.ingredient_b_id
          : row.ingredient_a_id),
    )?.inci_name ?? "Unknown ingredient";
  return (
    <>
      {!rows.length && <small>No pairings recorded yet.</small>}
      {rows.map((row) => (
        <details key={row.id}>
          <summary>
            {row.kind.replaceAll("_", " ")} · {ingredientDisplayName(name(row))}{" "}
            · {row.message} <SourceLink data={data} id={row.source_id} />
          </summary>
          <PairingForm ingredient={ingredient} data={data} row={row} />
          <RpcButton
            name="delete_ingredient_interaction"
            params={{ p_id: row.id }}
          >
            Delete pairing
          </RpcButton>
        </details>
      ))}
      <details>
        <summary>+ Add pairing</summary>
        <PairingForm
          key={round}
          ingredient={ingredient}
          data={data}
          onSaved={() => setRound(round + 1)}
        />
      </details>
    </>
  );
}

export function IngredientSections({ ingredient, data }: Props) {
  if (ingredient.merged_into_id) return null;
  const props = { ingredient, data };
  return (
    <>
      <section className="panel">
        <h2>Quick Facts & Summary</h2>
        <Block title="Profile & Summary">
          <ProfileEditor {...props} />
        </Block>
        <Block title="Quick Facts">
          <QuickFacts {...props} />
        </Block>
      </section>
      <Category number={1} title="Identity">
        <IdentityForm ingredient={ingredient} />
        <Block title="Aliases">
          <Aliases {...props} />
        </Block>
        <Block title="Origin">
          <TagGroup {...props} types={["origin"]} />
        </Block>
      </Category>
      <Category number={2} title="What it does">
        <Block title="Functions">
          <Functions {...props} />
        </Block>
        <Block title="Benefits">
          <TagGroup {...props} types={["benefit"]} />
        </Block>
        <Block title="How it works">
          <Notes {...props} kinds={["how_it_works"]} />
        </Block>
      </Category>
      <Category number={3} title="Who it suits">
        <TagGroup {...props} types={["skin_type", "concern", "flag"]} />
      </Category>
      <Category number={4} title="Safety & warnings">
        <Block title="Allergens">
          <TagGroup {...props} types={["allergen"]} />
        </Block>
        <Block title="Warnings">
          <Warnings {...props} />
        </Block>
      </Category>
      <IngredientRegulations ingredientId={props.ingredient.id} data={props.data} />
      <Category number={5} title="Regulation">
        <Regulations {...props} />
      </Category>
      <Category number={6} title="Using it">
        <Notes
          {...props}
          kinds={["usage_tip", "typical_concentration"]}
          includeUnknown
        />
      </Category>
      <Category number={7} title="Ingredient pairings">
        <Pairings {...props} />
      </Category>
    </>
  );
}
