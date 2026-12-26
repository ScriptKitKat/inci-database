import "server-only";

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
export async function fetchCosingRecord(ref: string) {
  if (!/^\d+$/.test(ref)) throw new Error("Invalid CosIng reference");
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
  const records = payload.results
    .map((row: { metadata?: Record<string, unknown> }) => row.metadata)
    .filter(
      (row: Record<string, unknown> | undefined) =>
        row &&
        Array.isArray(row.substanceId) &&
        row.substanceId.map(String).includes(ref) &&
        Array.isArray(row.itemType) &&
        row.itemType.includes("ingredient") &&
        Array.isArray(row.status) &&
        row.status.includes("Active"),
    );
  if (records.length !== 1)
    throw new Error("Active CosIng ingredient not found uniquely");
  const metadata: Record<string, unknown> = records[0];
  const values = (key: string): string[] => {
    const value = metadata[key];
    if (value == null) return [];
    if (!Array.isArray(value) || value.some((v) => typeof v !== "string"))
      throw new Error(`Invalid CosIng ${key}`);
    return value.map((v: string) => v.trim()).filter(Boolean);
  };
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
