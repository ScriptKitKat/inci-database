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
  resolvedFromSubstanceRef?: string;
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

async function findActiveRecords(
  ref: string,
  itemType: "ingredient" | "substance",
): Promise<Metadata[]> {
  const records = await searchRecords([{ term: { substanceId: ref } }], "10");
  return records.filter(
    (row) =>
      Array.isArray(row.substanceId) &&
      row.substanceId.map(String).includes(ref) &&
      Array.isArray(row.itemType) &&
      row.itemType.includes(itemType) &&
      Array.isArray(row.status) &&
      row.status.includes("Active"),
  );
}

function metadataValues(metadata: Metadata, key: string): string[] {
  const value = metadata[key];
  if (value == null) return [];
  if (!Array.isArray(value) || value.some((v) => typeof v !== "string"))
    throw new Error(`Invalid CosIng ${key}`);
  return value.map((v: string) => v.trim()).filter(Boolean);
}

function ingredientRecord(ref: string, metadata: Metadata): CosingRecord {
  const values = (key: string) => metadataValues(metadata, key);
  const names = values("inciName");
  if (names.length !== 1) throw new Error("Invalid CosIng INCI name");
  return {
    substanceId: ref,
    inciName: names[0],
    casNo: values("casNo").join(" / ") || null,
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
  const record = ingredientRecord(linkedRefs[0], linked[0]);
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
      { term: { status: "Active" } },
    ],
    "100",
  );
  const normalizedName = name.trim().toLowerCase();
  const ingredients = new Map<string, Metadata>();
  const substances = new Map<string, Metadata>();
  for (const metadata of records) {
    if (!metadataValues(metadata, "status").includes("Active")) continue;
    const itemTypes = metadataValues(metadata, "itemType");
    if (!itemTypes.includes("ingredient") && !itemTypes.includes("substance"))
      continue;
    const names = metadataValues(metadata, "inciName");
    if (names.length !== 1 || names[0].toLowerCase() !== normalizedName) continue;
    const refs = metadataValues(metadata, "substanceId");
    if (refs.length !== 1 || !/^\d+$/.test(refs[0]))
      throw new Error("Invalid CosIng reference");
    if (itemTypes.includes("ingredient")) ingredients.set(refs[0], metadata);
    else if (itemTypes.includes("substance")) substances.set(refs[0], metadata);
  }
  if (ingredients.size === 1) {
    const [ref, metadata] = [...ingredients][0];
    return ingredientRecord(ref, metadata);
  }
  if (ingredients.size === 0 && substances.size === 1) {
    const [ref, metadata] = [...substances][0];
    return resolveSubstanceRecord(ref, metadata);
  }
  throw new Error(noExactMatch);
}
