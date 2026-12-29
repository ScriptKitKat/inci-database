import "server-only";
import {
  normalizeIngredientQuery,
  stripParentheticalAliases,
} from "@/lib/shared/workspace";

const configUrl =
  "https://ec.europa.eu/growth/tools-databases/cosing/assets/env-json-config.json";
const searchUrl = "https://webgate.ec.europa.eu/es/search-api/rest/search";
let apiKey: Promise<string> | undefined;

async function getApiKey() {
  if (!apiKey) {
    apiKey = fetch(configUrl, { signal: AbortSignal.timeout(30000) })
      .then(async (response) => {
        if (!response.ok) throw new Error("CosIng configuration unavailable");
        const config = await response.json();
        if (typeof config.euSearchApiKey !== "string" || !config.euSearchApiKey)
          throw new Error("CosIng API key unavailable");
        return config.euSearchApiKey as string;
      })
      .catch((error) => {
        apiKey = undefined;
        throw error;
      });
  }
  return apiKey;
}
export type CosingRecord = {
  substanceId: string;
  inciName: string;
  casNo: string | null;
  ecNo: string | null;
  functionName: string[];
  otherNames: string[];
  annexEntries: CosingAnnexEntry[];
  resolvedFromSubstanceRef?: string;
};

export type CosingAnnexEntry = {
  annex: string;
  referenceNo: string;
  maxConcentration: string | null;
  productTypes: string | null;
  conditions: string | null;
};

type Metadata = Record<string, unknown>;

async function searchRecords(
  must: unknown[],
  pageSize: string,
): Promise<Metadata[]> {
  const url = new URL(searchUrl);
  url.search = new URLSearchParams({
    apiKey: await getApiKey(),
    text: "*",
    pageSize,
    pageNumber: "1",
  }).toString();
  const form = new FormData();
  form.append(
    "query",
    new Blob([JSON.stringify({ bool: { must } })], {
      type: "application/json",
    }),
    "query.json",
  );
  const response = await fetch(url, {
    method: "POST",
    body: form,
    signal: AbortSignal.timeout(30000),
    cache: "no-store",
  });
  if (!response.ok)
    throw new Error(`CosIng lookup failed (${response.status})`);
  const payload = await response.json();
  if (!Array.isArray(payload.results))
    throw new Error("Invalid CosIng response");
  return payload.results
    .map((row: { metadata?: Metadata }) => row.metadata)
    .filter((row: Metadata | undefined): row is Metadata => Boolean(row));
}

type CosingStatus = "active" | "blank" | "inactive";

function cosingStatus(metadata: Metadata): CosingStatus {
  const value = metadata.status;
  if (value == null) return "blank";
  const values = Array.isArray(value) ? value : [value];
  if (values.some((entry) => typeof entry !== "string")) return "inactive";
  const statuses = (values as string[]).map((entry) => entry.trim()).filter(Boolean);
  if (statuses.length === 0) return "blank";
  return statuses.every((status) => status.toLowerCase() === "active")
    ? "active"
    : "inactive";
}

function preferExplicitlyActive<T>(
  entries: T[],
  statusOf: (entry: T) => CosingStatus,
): T[] {
  const explicit = entries.filter((entry) => statusOf(entry) === "active");
  return explicit.length > 0 ? explicit : entries;
}

async function findActiveRecords(
  ref: string,
  itemType: "ingredient" | "substance",
): Promise<Metadata[]> {
  const records = await searchRecords([{ term: { substanceId: ref } }], "10");
  const matches = records.filter(
    (row) =>
      Array.isArray(row.substanceId) &&
      row.substanceId.map(String).includes(ref) &&
      Array.isArray(row.itemType) &&
      row.itemType.includes(itemType) &&
      cosingStatus(row) !== "inactive",
  );
  return preferExplicitlyActive(matches, cosingStatus);
}

function metadataValues(metadata: Metadata, key: string): string[] {
  const value = metadata[key];
  if (value == null) return [];
  if (!Array.isArray(value) || value.some((v) => typeof v !== "string"))
    throw new Error(`Invalid CosIng ${key}`);
  return value.map((v: string) => v.trim()).filter(Boolean);
}

async function ingredientRecord(
  ref: string,
  metadata: Metadata,
): Promise<CosingRecord> {
  const values = (key: string) => metadataValues(metadata, key);
  const names = values("inciName");
  if (names.length !== 1) throw new Error("Invalid CosIng INCI name");
  const { substances, annexEntries } = await ingredientAnnexEntries(metadata);
  const casNumbers = values("casNo");
  const substanceCasNumbers = [
    ...new Set(substances.flatMap((row) => metadataValues(row, "casNo"))),
  ];
  return {
    substanceId: ref,
    inciName: names[0],
    casNo: (casNumbers.length ? casNumbers : substanceCasNumbers).join(" / ") || null,
    annexEntries,
    ecNo: values("ecNo").join(" / ") || null,
    functionName: [...new Set(values("functionName"))],
    otherNames: [
      ...new Set(
        ["inciUsaName", "innName", "phEurName", "chemicalName"].flatMap(values),
      ),
    ],
  };
}

export async function fetchCosingRecord(ref: string): Promise<CosingRecord> {
  if (!/^\d+$/.test(ref)) throw new Error("Invalid CosIng reference");
  const ingredients = await findActiveRecords(ref, "ingredient");
  if (ingredients.length === 1) return ingredientRecord(ref, ingredients[0]);
  const notFound = "Active CosIng ingredient not found uniquely";
  if (ingredients.length !== 0) throw new Error(notFound);
  const substances = await findActiveRecords(ref, "substance");
  if (substances.length !== 1) throw new Error(notFound);
  return resolveSubstanceRecord(ref, substances[0]);
}

async function resolveSubstanceRecord(
  ref: string,
  substance: Metadata,
): Promise<CosingRecord> {
  const notFound = "Active CosIng ingredient not found uniquely";
  const linkedRefs = [
    ...new Set(
      (Array.isArray(substance.identifiedIngredient)
        ? substance.identifiedIngredient
        : [])
        .filter((value): value is string => typeof value === "string")
        .map((value) => value.trim())
        .filter((value) => /^\d+$/.test(value)),
    ),
  ];
  if (linkedRefs.length > 1)
    throw new Error(
      `CosIng ref ${ref} is a substance linked to multiple ingredients (${linkedRefs.join(", ")}); use a specific ingredient ref`,
    );
  if (linkedRefs.length !== 1 || linkedRefs[0] === ref) throw new Error(notFound);
  const linked = await findActiveRecords(linkedRefs[0], "ingredient");
  if (linked.length !== 1) throw new Error(notFound);
  const record = await ingredientRecord(linkedRefs[0], linked[0]);
  record.otherNames = [
    ...new Set([
      ...record.otherNames,
      ...[
        "inciName",
        "innName",
        "phEurName",
        "inciUsaName",
        "nameOfCommonIngredientsGlossary",
      ].flatMap((key) => metadataValues(substance, key)),
    ]),
  ].filter(
    (name) => normalizeIngredientQuery(name) !== normalizeIngredientQuery(record.inciName),
  );
  return { ...record, resolvedFromSubstanceRef: ref };
}

const noExactMatch =
  "No exact active CosIng match found; enter a CosIng reference or URL";

export async function searchCosingByName(name: string): Promise<CosingRecord> {
  try {
    return await lookupExactCosingName(name);
  } catch (error) {
    if (!(error instanceof Error) || error.message !== noExactMatch) throw error;
    const strippedName = stripParentheticalAliases(name);
    if (!strippedName || strippedName === name.trim()) throw error;
    const record = await lookupExactCosingName(strippedName);
    record.otherNames = [...new Set([...record.otherNames, name.trim()])].filter(
      (alias) =>
        normalizeIngredientQuery(alias) !==
        normalizeIngredientQuery(record.inciName),
    );
    return record;
  }
}

async function lookupExactCosingName(name: string): Promise<CosingRecord> {
  const records = await searchRecords(
    [
      {
        text: {
          query: name.replace(/([+\-=!(){}\[\]^"~*?:\\/|&<>])/g, "\\$1"),
          fields: ["inciName.exact"],
          defaultOperator: "AND",
        },
      },
      {
        bool: {
          should: [
            { term: { status: "Active" } },
            { bool: { must_not: [{ exists: { field: "status" } }] } },
          ],
          minimum_should_match: 1,
        },
      },
    ],
    "100",
  );
  const normalizedName = name.trim().toLowerCase();
  const ingredients = new Map<string, Metadata>();
  const substances = new Map<string, Metadata>();
  for (const metadata of records) {
    if (cosingStatus(metadata) === "inactive") continue;
    const itemTypes = metadataValues(metadata, "itemType");
    if (!itemTypes.includes("ingredient") && !itemTypes.includes("substance"))
      continue;
    const names = metadataValues(metadata, "inciName");
    if (names.length !== 1 || names[0].toLowerCase() !== normalizedName) continue;
    const refs = metadataValues(metadata, "substanceId");
    if (refs.length !== 1 || !/^\d+$/.test(refs[0]))
      throw new Error("Invalid CosIng reference");
    const matches = itemTypes.includes("ingredient") ? ingredients : substances;
    const existing = matches.get(refs[0]);
    if (existing && cosingStatus(existing) === "active") continue;
    matches.set(refs[0], metadata);
  }
  const preferredIngredients = preferExplicitlyActive(
    [...ingredients.values()],
    cosingStatus,
  );
  const preferredSubstances = preferExplicitlyActive(
    [...substances.values()],
    cosingStatus,
  );
  if (preferredIngredients.length === 1) {
    const metadata = preferredIngredients[0];
    const ref = metadataValues(metadata, "substanceId")[0];
    return ingredientRecord(ref, metadata);
  }
  if (preferredIngredients.length === 0 && preferredSubstances.length === 1) {
    const metadata = preferredSubstances[0];
    const ref = metadataValues(metadata, "substanceId")[0];
    return resolveSubstanceRecord(ref, metadata);
  }
  throw new Error(noExactMatch);
}
async function ingredientAnnexEntries(metadata: Metadata) {
  const raw = metadata.cosmeticRestriction ?? "";
  const restriction = Array.isArray(raw) ? raw.join("\n") : raw;
  if (typeof restriction !== "string")
    throw new Error("Invalid CosIng cosmeticRestriction");
  const references = [
    ...new Set(
      [...restriction.matchAll(/\b(II|III|IV|V|VI)\/([0-9]+[a-z]?)\b/g)].map(
        (match) => `${match[1]}/${match[2]}`,
      ),
    ),
  ];
  const linked = [...new Set(metadataValues(metadata, "identifiedIngredient"))];
  if (linked.some((ref) => !/^[0-9]+$/.test(ref)))
    throw new Error("Invalid CosIng annex reference");
  const records = linked.length
    ? await searchRecords(
        [{ terms: { substanceId: linked } }],
        String(Math.max(100, linked.length)),
      )
    : [];
  const substances = records.filter(
    (row) =>
      metadataValues(row, "itemType").includes("substance") &&
      metadataValues(row, "substanceId").some((ref) => linked.includes(ref)) &&
      cosingStatus(row) !== "inactive",
  );
  const cleanValues = (row: Metadata, key: string) =>
    metadataValues(row, key).filter((value) => value.toLowerCase() !== "<empty>");
  const annexEntries: CosingAnnexEntry[] = references.map((key) => {
    const [annex, referenceNo] = key.split("/");
    const matches = substances.filter(
      (row) =>
        cleanValues(row, "annexNo").includes(annex) &&
        cleanValues(row, "refNo").includes(referenceNo),
    );
    const detail = (keys: string[]) =>
      [...new Set(matches.flatMap((row) => keys.flatMap((field) => cleanValues(row, field))))]
        .join("\n") || null;
    return {
      annex,
      referenceNo,
      maxConcentration: detail(["maximumConcentration"]),
      productTypes: detail(["productTypeBodyParts"]),
      conditions: detail(["wordingOfConditions", "other", "otherRestrictions"]),
    };
  });
  return { substances, annexEntries };
}
