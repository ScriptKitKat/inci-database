import "server-only";
import { normalizeIngredientQuery } from "@/lib/shared/workspace";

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

async function findActiveRecords(
  ref: string,
  itemType: "ingredient" | "substance",
): Promise<Metadata[]> {
  const url = new URL(searchUrl);
  url.search = new URLSearchParams({
    apiKey: await getApiKey(),
    text: "*",
    pageSize: "10",
    pageNumber: "1",
  }).toString();
  const form = new FormData();
  form.append(
    "query",
    new Blob(
      [JSON.stringify({ bool: { must: [{ term: { substanceId: ref } }] } })],
      { type: "application/json" },
    ),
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
    .map((row: { metadata?: Record<string, unknown> }) => row.metadata)
    .filter(
      (row: Record<string, unknown> | undefined) =>
        row &&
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
  const substance = substances[0];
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
