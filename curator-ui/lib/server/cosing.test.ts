import { afterEach, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));
import { fetchCosingRecord } from "./cosing";

afterEach(() => vi.unstubAllGlobals());

it("fetches reference metadata, deduplicates enrichment, caches the API key and rejects missing records", async () => {
  const metadata = {
    substanceId: ["34040"],
    inciName: ["GLYCERIN"],
    itemType: ["ingredient"],
    status: ["Active"],
    casNo: ["56-81-5"],
    ecNo: ["200-289-5"],
    functionName: ["HUMECTANT", "HUMECTANT"],
    inciUsaName: ["Glycerin"],
    innName: ["glycerol"],
    phEurName: [],
    chemicalName: ["glycerol"],
  };
  const fetcher = vi
    .fn()
    .mockResolvedValueOnce({
      ok: true,
      json: async () => ({ euSearchApiKey: "test-key" }),
    })
    .mockResolvedValueOnce({
      ok: true,
      json: async () => ({ results: [{ metadata }] }),
    })
    .mockResolvedValue({ ok: true, json: async () => ({ results: [] }) });
  vi.stubGlobal("fetch", fetcher);
  expect(await fetchCosingRecord("34040")).toEqual({
    substanceId: "34040",
    inciName: "GLYCERIN",
    casNo: "56-81-5",
    ecNo: "200-289-5",
    functionName: ["HUMECTANT"],
    otherNames: ["Glycerin", "glycerol"],
  });
  expect(fetcher.mock.calls[1][0].searchParams.get("pageSize")).toBe("10");
  expect(fetcher.mock.calls[1][1].body.get("query")).toBeTruthy();
  await expect(fetchCosingRecord("99999")).rejects.toThrow(
    "not found uniquely",
  );
  expect(fetcher).toHaveBeenCalledTimes(4);
  await expect(fetchCosingRecord("invalid")).rejects.toThrow(
    "Invalid CosIng reference",
  );
  expect(fetcher).toHaveBeenCalledTimes(4);
});

const substanceName = "2-Ethylhexyl 4-methoxycinnamate / Octinoxate";
const description =
  "Ethylhexyl Methoxycinnamate is the ester of 2-ethylhexyl alcohol and methoxycinnamic acid.";
const substanceMetadata = {
  substanceId: ["28816"],
  itemType: ["substance"],
  status: ["Active"],
  inciName: [substanceName],
  innName: ["octinoxate"],
  phEurName: [],
  inciUsaName: [],
  nameOfCommonIngredientsGlossary: ["ETHYLHEXYL METHOXYCINNAMATE"],
  chemicalName: [description],
  identifiedIngredient: ["33886"],
};
const ingredientMetadata = {
  substanceId: ["33886"],
  itemType: ["ingredient"],
  status: ["Active"],
  inciName: ["ETHYLHEXYL METHOXYCINNAMATE"],
  innName: ["octinoxate"],
  chemicalName: ["2-Ethylhexyl 4-methoxycinnamate"],
  identifiedIngredient: ["28816"],
  functionName: ["LIGHT STABILIZER", "UV ABSORBER", "UV FILTER"],
};

function mockRecords(records: Record<string, Record<string, unknown>[]>) {
  const requested: string[] = [];
  vi.stubGlobal(
    "fetch",
    vi.fn(async (_url: unknown, options?: RequestInit) => {
      if (!options?.body)
        return { ok: true, json: async () => ({ euSearchApiKey: "test-key" }) };
      const query = (options.body as FormData).get("query") as Blob;
      const text = await new Promise<string>((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(String(reader.result));
        reader.onerror = () => reject(reader.error);
        reader.readAsText(query);
      });
      const ref = JSON.parse(text).bool.must[0].term.substanceId;
      requested.push(ref);
      return {
        ok: true,
        json: async () => ({
          results: (records[ref] ?? []).map((metadata) => ({ metadata })),
        }),
      };
    }),
  );
  return requested;
}

it("resolves a substance to its single active ingredient and merges only useful names", async () => {
  const requested = mockRecords({
    "28816": [{
      ...substanceMetadata,
      identifiedIngredient: [" 33886 ", "33886", "invalid", 12345],
    }],
    "33886": [ingredientMetadata],
  });
  const record = await fetchCosingRecord("28816");
  expect(record).toEqual({
    substanceId: "33886",
    inciName: "ETHYLHEXYL METHOXYCINNAMATE",
    resolvedFromSubstanceRef: "28816",
    casNo: null,
    ecNo: null,
    functionName: ["LIGHT STABILIZER", "UV ABSORBER", "UV FILTER"],
    otherNames: ["octinoxate", "2-Ethylhexyl 4-methoxycinnamate", substanceName],
  });
  expect(record.otherNames).not.toContain(description);
  expect(requested).toEqual(["28816", "28816", "33886"]);
});

it("rejects substances linked to multiple ingredient refs and lists the candidates", async () => {
  mockRecords({
    "28816": [{ ...substanceMetadata, identifiedIngredient: ["33886", "12345"] }],
  });
  await expect(fetchCosingRecord("28816")).rejects.toThrow(
    "CosIng ref 28816 is a substance linked to multiple ingredients (33886, 12345); use a specific ingredient ref",
  );
});

it.each([{ refs: [] }, { refs: ["28816"] }, { refs: ["invalid", " "] }])(
  "rejects substances without a distinct valid linked ref: $refs",
  async ({ refs }) => {
    mockRecords({ "28816": [{ ...substanceMetadata, identifiedIngredient: refs }] });
    await expect(fetchCosingRecord("28816")).rejects.toThrow(
      "Active CosIng ingredient not found uniquely",
    );
  },
);

it("rejects a linked ref without an active ingredient without following another substance", async () => {
  const requested = mockRecords({
    "28816": [substanceMetadata],
    "33886": [
      { ...ingredientMetadata, status: ["Inactive"] },
      {
        ...substanceMetadata,
        substanceId: ["33886"],
        identifiedIngredient: ["12345"],
      },
    ],
    "12345": [{ ...ingredientMetadata, substanceId: ["12345"] }],
  });
  await expect(fetchCosingRecord("28816")).rejects.toThrow(
    "Active CosIng ingredient not found uniquely",
  );
  expect(requested).toEqual(["28816", "28816", "33886"]);
});
