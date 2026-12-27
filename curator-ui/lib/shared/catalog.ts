import type { ProposalItem, Snapshot } from "./types";
import { ingredientDisplayName } from "./workspace";

export const ratings = ["wowza", "goodie", "neutral", "ew_ew", "unrated"];
export const tagTypes = [
  "benefit",
  "concern",
  "allergen",
  "skin_type",
  "origin",
  "flag",
];
export const noteKinds = [
  "how_it_works",
  "usage_tip",
  "typical_concentration",
  "quick_fact",
];
export const warningKinds = [
  "time_of_day",
  "sun_sensitivity",
  "body_area",
  "irritation",
  "interaction",
];
export const warningScopes = ["am", "pm", "eye_area", "lips", "broken_skin"];
export const severities = ["info", "caution", "avoid"];
export const regulationStatuses = [
  "allowed",
  "restricted",
  "prohibited",
  "not_listed",
];
export const interactionKinds = ["avoid", "caution", "works_well"];
export const sourceSupports = ["existence", "function", "regulation", "rating"];

export type Option = string | { value: string; label: string };
export const scopeOptions: Option[] = [
  { value: "", label: "None / General" },
  ...warningScopes,
];

export const proposalKinds = [
  "identity",
  "alias",
  "profile",
  "function",
  "tag",
  "note",
  "warning",
  "regulation",
  "interaction",
] as const;
export type ProposalKind = (typeof proposalKinds)[number];
export const proposalKindLabels: Record<ProposalKind, string> = {
  identity: "Identity",
  alias: "Alias",
  profile: "Profile",
  function: "Function",
  tag: "Tag",
  note: "Note",
  warning: "Warning",
  regulation: "Regulation",
  interaction: "Ingredient pairing",
};

export type ProposalField = {
  key: string;
  label: string;
  input:
    | "text"
    | "textarea"
    | "date"
    | "number"
    | "select"
    | "function"
    | "ingredient";
  required?: boolean;
  options?: Option[];
};
export const proposalFields: Record<ProposalKind, ProposalField[]> = {
  identity: [
    { key: "cas_no", label: "CAS number", input: "text" },
    { key: "ec_no", label: "EC number", input: "text" },
  ],
  alias: [{ key: "alias", label: "Alias", input: "text", required: true }],
  profile: [
    {
      key: "rating",
      label: "Rating",
      input: "select",
      options: ratings,
      required: true,
    },
    { key: "summary", label: "Summary", input: "textarea", required: true },
  ],
  function: [
    { key: "code", label: "Function", input: "function", required: true },
  ],
  tag: [
    {
      key: "type",
      label: "Tag type",
      input: "select",
      options: tagTypes,
      required: true,
    },
    { key: "label", label: "Label", input: "text", required: true },
  ],
  note: [
    {
      key: "note_kind",
      label: "Note kind",
      input: "select",
      options: noteKinds,
      required: true,
    },
    { key: "body", label: "Body", input: "textarea", required: true },
    { key: "sort_order", label: "Sort order", input: "number" },
  ],
  warning: [
    {
      key: "warning_kind",
      label: "Warning kind",
      input: "select",
      options: warningKinds,
      required: true,
    },
    { key: "scope", label: "Scope", input: "select", options: scopeOptions },
    {
      key: "severity",
      label: "Severity",
      input: "select",
      options: severities,
      required: true,
    },
    { key: "message", label: "Message", input: "textarea", required: true },
  ],
  regulation: [
    { key: "authority", label: "Authority", input: "text", required: true },
    {
      key: "status",
      label: "Status",
      input: "select",
      options: regulationStatuses,
      required: true,
    },
    { key: "checked_at", label: "Checked at", input: "date", required: true },
    { key: "annex_ref", label: "Annex reference", input: "text" },
    { key: "max_concentration", label: "Maximum concentration", input: "text" },
    { key: "conditions", label: "Conditions", input: "textarea" },
  ],
  interaction: [
    {
      key: "other_ingredient_id",
      label: "Other ingredient",
      input: "ingredient",
      required: true,
    },
    {
      key: "interaction_kind",
      label: "Pairing kind",
      input: "select",
      options: interactionKinds,
      required: true,
    },
    { key: "message", label: "Message", input: "textarea", required: true },
  ],
};

export function optionValue(option: Option) {
  return typeof option === "string" ? option : option.value;
}
export function optionLabel(option: Option) {
  return typeof option === "string" ? option : option.label;
}
export function isProposalKind(kind: string): kind is ProposalKind {
  return (proposalKinds as readonly string[]).includes(kind);
}
export function blankProposalItem(kind: ProposalKind): ProposalItem {
  const item: ProposalItem = { kind };
  for (const field of proposalFields[kind])
    item[field.key] =
      field.required && field.options ? optionValue(field.options[0]) : "";
  return item;
}

const sourceUrlPattern = /^https?:\/\/[^/\s]+(\/\S*)?$/;
export function validSourceUrl(value: string) {
  if (!sourceUrlPattern.test(value)) return false;
  const url = new URL(value);
  return !url.username && !url.password;
}
function validDate(value: string) {
  return (
    /^\d{4}-\d{2}-\d{2}$/.test(value) &&
    !Number.isNaN(Date.parse(value)) &&
    new Date(value).toISOString().slice(0, 10) === value
  );
}

export function draftItemPayload(
  item: ProposalItem,
  data: Pick<Snapshot, "ingredients" | "functions">,
  ingredientId: string,
): ProposalItem | string {
  const kind = item.kind;
  if (!isProposalKind(kind)) return `Unsupported item kind "${kind}"`;
  const payload: ProposalItem = { kind };
  for (const field of proposalFields[kind]) {
    const value = String(item[field.key] ?? "").trim();
    if (!value) {
      if (field.required) return `${field.label} is required`;
      continue;
    }
    if (field.options && !field.options.map(optionValue).includes(value))
      return `${field.label} must be one of the listed options`;
    if (field.input === "number") {
      if (!/^\d+$/.test(value)) return `${field.label} must be a whole number`;
      payload[field.key] = Number(value);
    } else payload[field.key] = value;
  }
  const source = String(item.source_url ?? "").trim();
  if (source) {
    if (!validSourceUrl(source)) return "Source URL must be an http(s) link";
    payload.source_url = source;
  }
  if (kind === "identity" && !payload.cas_no && !payload.ec_no)
    return "Add a CAS or EC number";
  if (kind === "function") {
    const row = data.functions.find((f) => f.code === payload.code);
    if (!row) return "Choose a controlled function";
    payload.label = row.label;
  }
  if (kind === "regulation" && !validDate(String(payload.checked_at)))
    return "Checked at must be a valid date";
  if (kind === "interaction") {
    const other = data.ingredients.find(
      (i) => i.id === payload.other_ingredient_id,
    );
    if (
      !other ||
      other.id === ingredientId ||
      !other.verified_at ||
      other.merged_into_id
    )
      return "Choose another verified, active ingredient";
  }
  return payload;
}

export function describeProposalItem(
  item: ProposalItem,
  data: Pick<Snapshot, "ingredients" | "functions">,
) {
  const text = (key: string) => String(item[key] ?? "").trim();
  if (!isProposalKind(item.kind)) return item.kind;
  const label = proposalKindLabels[item.kind];
  const detail = {
    identity: [
      text("cas_no") && `CAS ${text("cas_no")}`,
      text("ec_no") && `EC ${text("ec_no")}`,
    ]
      .filter(Boolean)
      .join(" · "),
    alias: text("alias"),
    profile: [text("rating"), text("summary")].filter(Boolean).join(" · "),
    function:
      data.functions.find((f) => f.code === text("code"))?.label ??
      text("code"),
    tag: [text("type"), text("label")].filter(Boolean).join(" · "),
    note: [text("note_kind"), text("body")].filter(Boolean).join(" · "),
    warning: [text("warning_kind"), text("scope") || "general", text("message")]
      .filter(Boolean)
      .join(" · "),
    regulation: [text("authority"), text("status")].filter(Boolean).join(" · "),
    interaction: [
      text("interaction_kind"),
      ingredientDisplayName(
        data.ingredients.find((i) => i.id === text("other_ingredient_id"))
          ?.inci_name ?? "",
      ),
    ]
      .filter(Boolean)
      .join(" · "),
  }[item.kind];
  return detail ? `${label} · ${detail}` : label;
}

export function isQuickFactItem(item: ProposalItem) {
  return item.kind === "note" && item.note_kind === "quick_fact";
}
export function draftOverviewRank(item: ProposalItem) {
  if (item.kind === "profile") return 0;
  if (isQuickFactItem(item)) return 1;
  return 2;
}
export function orderDraftEntries<T extends { item: ProposalItem }>(
  entries: T[],
) {
  return entries
    .map((entry, index) => ({ entry, index }))
    .sort(
      (a, b) =>
        draftOverviewRank(a.entry.item) - draftOverviewRank(b.entry.item) ||
        a.index - b.index,
    )
    .map(({ entry }) => entry);
}

export const draftSections = [
  "summary",
  "quick_facts",
  "notes",
  "functions",
  "tags",
  "warnings",
  "regulations",
  "pairings",
] as const;
export type DraftSection = (typeof draftSections)[number];
export const draftSectionLabels: Record<DraftSection, string> = {
  summary: "Summary & rating",
  quick_facts: "Quick facts",
  notes: "How it works & usage",
  functions: "Functions",
  tags: "Tags",
  warnings: "Warnings",
  regulations: "Regulations",
  pairings: "Pairings",
};
export function missingDraftSections(
  ingredientId: string,
  data: Pick<
    Snapshot,
    | "ingredient_notes"
    | "ingredient_profiles"
    | "ingredient_functions"
    | "ingredient_tags"
    | "ingredient_warnings"
    | "ingredient_regulations"
    | "ingredient_interactions"
  >,
): DraftSection[] {
  const notes = data.ingredient_notes.filter(
    (note) => note.ingredient_id === ingredientId,
  );
  const present: Record<DraftSection, boolean> = {
    summary: data.ingredient_profiles.some(
      (profile) => profile.ingredient_id === ingredientId,
    ),
    quick_facts: notes.some((note) => note.kind === "quick_fact"),
    notes: notes.some((note) =>
      ["how_it_works", "usage_tip", "typical_concentration"].includes(
        note.kind,
      ),
    ),
    functions: data.ingredient_functions.some(
      (row) => row.ingredient_id === ingredientId,
    ),
    tags: data.ingredient_tags.some(
      (row) => row.ingredient_id === ingredientId,
    ),
    warnings: data.ingredient_warnings.some(
      (row) => row.ingredient_id === ingredientId,
    ),
    regulations: data.ingredient_regulations.some(
      (row) => row.ingredient_id === ingredientId,
    ),
    pairings: data.ingredient_interactions.some(
      (row) =>
        row.ingredient_a_id === ingredientId ||
        row.ingredient_b_id === ingredientId,
    ),
  };
  return draftSections.filter((section) => !present[section]);
}
