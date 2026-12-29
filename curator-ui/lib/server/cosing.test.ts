import { afterEach, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));
import { fetchCosingRecord, searchCosingByName } from "./cosing";
import { stripParentheticalAliases } from "@/lib/shared/workspace";

afterEach(() => vi.unstubAllGlobals());

it.each([
  ["Brassica Campestris (Rapeseed) Sterols", "Brassica Campestris Sterols"],
  ["Theobroma Cacao(Cocoa) Extract", "Theobroma Cacao Extract"],
  [
    "Melaleuca Alternifolia (Tea Tree) Leaf Oil",
    "Melaleuca Alternifolia Leaf Oil",
  ],
  [
    "Hypericum Perforatum (St. John's Wort) Extract",
    "Hypericum Perforatum Extract",
  ],
  ["Sodium (C14-16) Olefin Sulfonate", "Sodium (C14-16) Olefin Sulfonate"],
  ["Ethyl (4-methoxyphenyl) Acetate", "Ethyl (4-methoxyphenyl) Acetate"],
  ["  Oryza  Sativa (Rice)  Bran Extract  ", "Oryza Sativa Bran Extract"],
])(
  "strips common names without removing chemical parentheses: %s",
  (name, expected) => {
    expect(stripParentheticalAliases(name)).toBe(expected);
  },
);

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
    annexEntries: [],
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
      const clause = JSON.parse(text).bool.must[0];
      const ref = clause.term?.substanceId ?? clause.terms?.substanceId.join(",") ?? clause.text.query;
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
    annexEntries: [],
    ecNo: null,
    functionName: ["LIGHT STABILIZER", "UV ABSORBER", "UV FILTER"],
    otherNames: ["octinoxate", "2-Ethylhexyl 4-methoxycinnamate", substanceName],
  });
  expect(record.otherNames).not.toContain(description);
  expect(requested).toEqual(["28816", "28816", "33886", "28816"]);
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

const noExactMatch =
  "No exact active CosIng match found; enter a CosIng reference or URL";
const camelliaMetadata = {
  substanceId: ["55223"],
  inciName: ["CAMELLIA SINENSIS LEAF WATER"],
  itemType: ["ingredient"],
  status: ["Active"],
};

const brassicaName = "Brassica Campestris (Rapeseed) Sterols";
const escapedBrassicaName = "Brassica Campestris \\(Rapeseed\\) Sterols";
const brassicaMetadata = {
  substanceId: ["55224"],
  inciName: ["BRASSICA CAMPESTRIS STEROLS"],
  itemType: ["ingredient"],
  status: ["Active"],
};

it("retries a botanical name without its common name after the original has no exact match", async () => {
  const requested = mockRecords({
    [escapedBrassicaName]: [],
    "Brassica Campestris Sterols": [{
      ...brassicaMetadata,
      inciUsaName: ["Brassica Campestris Sterols", "Brassica Campestris Sterols"],
    }],
  });
  const record = await searchCosingByName(brassicaName);
  expect(requested).toEqual([escapedBrassicaName, "Brassica Campestris Sterols"]);
  expect(record.inciName).toBe("BRASSICA CAMPESTRIS STEROLS");
  expect(record.otherNames).toEqual([brassicaName]);
});

it("prefers an exact original parenthetical name without retrying", async () => {
  const requested = mockRecords({
    [escapedBrassicaName]: [{ ...brassicaMetadata, inciName: [brassicaName] }],
    "Brassica Campestris Sterols": [brassicaMetadata],
  });
  expect((await searchCosingByName(brassicaName)).inciName).toBe(brassicaName);
  expect(requested).toEqual([escapedBrassicaName]);
});

it("resolves a stripped botanical name through a single-linked substance", async () => {
  const requested = mockRecords({
    "Brassica Campestris Sterols": [{
      ...brassicaMetadata,
      substanceId: ["55225"],
      itemType: ["substance"],
      identifiedIngredient: ["55224"],
    }],
    "55224": [brassicaMetadata],
  });
  const record = await searchCosingByName(brassicaName);
  expect(requested).toEqual([
    escapedBrassicaName,
    "Brassica Campestris Sterols",
    "55224",
  ]);
  expect(record).toEqual(
    expect.objectContaining({
      inciName: "BRASSICA CAMPESTRIS STEROLS",
      resolvedFromSubstanceRef: "55225",
      otherNames: [brassicaName],
    }),
  );
});

it("keeps the no-match error when the stripped botanical name also has no match", async () => {
  const requested = mockRecords({});
  await expect(searchCosingByName(brassicaName)).rejects.toThrow(noExactMatch);
  expect(requested).toEqual([escapedBrassicaName, "Brassica Campestris Sterols"]);
});

it.each([
  {
    label: "network failure",
    response: new Error("Network unavailable"),
    message: "Network unavailable",
  },
  {
    label: "HTTP failure",
    response: { ok: false, status: 503 },
    message: "CosIng lookup failed (503)",
  },
  {
    label: "invalid response",
    response: { ok: true, json: async () => ({}) },
    message: "Invalid CosIng response",
  },
])(
  "does not retry a parenthetical name after $label",
  async ({ response, message }) => {
    const fetcher = vi.fn(async (_url: unknown, options?: RequestInit) => {
      if (!options?.body)
        return { ok: true, json: async () => ({ euSearchApiKey: "test-key" }) };
      if (response instanceof Error) throw response;
      return response;
    });
    vi.stubGlobal("fetch", fetcher);
    await expect(searchCosingByName(brassicaName)).rejects.toThrow(message);
    expect(fetcher.mock.calls.filter(([, options]) => options?.body)).toHaveLength(1);
  },
);

async function requestQuery(call: unknown[]) {
  const options = call[1] as RequestInit;
  const query = (options.body as FormData).get("query") as Blob;
  const text = await new Promise<string>((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result));
    reader.onerror = () => reject(reader.error);
    reader.readAsText(query);
  });
  return JSON.parse(text);
}

it("finds a case-insensitive exact active ingredient and deduplicates its ref", async () => {
  const name = " Camellia Sinensis Leaf Water ";
  mockRecords({
    [name]: [
      camelliaMetadata,
      camelliaMetadata,
      { ...camelliaMetadata, substanceId: ["99999"], status: ["Inactive"] },
      { ...substanceMetadata, inciName: [name] },
    ],
  });
  await expect(searchCosingByName(name)).resolves.toEqual({
    substanceId: "55223",
    inciName: "CAMELLIA SINENSIS LEAF WATER",
    casNo: null,
    annexEntries: [],
    ecNo: null,
    functionName: [],
    otherNames: [],
  });
  const call = vi.mocked(fetch).mock.calls.find(([, options]) => options?.body)!;
  const url = call[0] as URL;
  expect(url.searchParams.get("pageSize")).toBe("100");
  expect(url.searchParams.get("pageNumber")).toBe("1");
  expect(await requestQuery(call)).toEqual({
    bool: {
      must: [
        {
          text: {
            query: name,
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
    },
  });
});

it.each([
  { label: "no results", records: [] },
  {
    label: "partial matches",
    records: [{ ...camelliaMetadata, inciName: ["HYDROLYZED GLYCERIN"] }],
  },
  {
    label: "inactive matches",
    records: [{ ...camelliaMetadata, inciName: ["GLYCERIN"], status: ["Inactive"] }],
  },
  {
    label: "multiple INCI names",
    records: [{ ...camelliaMetadata, inciName: ["GLYCERIN", "OTHER"] }],
  },
  {
    label: "ambiguous ingredient refs",
    records: [
      { ...camelliaMetadata, inciName: ["GLYCERIN"] },
      { ...camelliaMetadata, inciName: ["GLYCERIN"], substanceId: ["12345"] },
      { ...substanceMetadata, inciName: ["GLYCERIN"] },
    ],
  },
  {
    label: "ambiguous substance refs",
    records: [
      { ...substanceMetadata, inciName: ["GLYCERIN"] },
      { ...substanceMetadata, inciName: ["GLYCERIN"], substanceId: ["12345"] },
    ],
  },
])("rejects $label for a name lookup", async ({ records }) => {
  mockRecords({ Glycerin: records });
  await expect(searchCosingByName("Glycerin")).rejects.toThrow(noExactMatch);
});

it("escapes the name query and resolves a unique exact substance to its ingredient", async () => {
  const escapedName = "2\\-Ethylhexyl 4\\-methoxycinnamate \\/ Octinoxate";
  const requested = mockRecords({
    [escapedName]: [substanceMetadata, substanceMetadata],
    "33886": [ingredientMetadata],
  });
  await expect(searchCosingByName(substanceName)).resolves.toEqual({
    substanceId: "33886",
    inciName: "ETHYLHEXYL METHOXYCINNAMATE",
    resolvedFromSubstanceRef: "28816",
    casNo: null,
    annexEntries: [],
    ecNo: null,
    functionName: ["LIGHT STABILIZER", "UV ABSORBER", "UV FILTER"],
    otherNames: ["octinoxate", "2-Ethylhexyl 4-methoxycinnamate", substanceName],
  });
  expect(requested).toEqual([escapedName, "33886", "28816"]);
});

const teaTreeMetadata = {
  substanceId: ["102660"],
  inciName: ["MELALEUCA ALTERNIFOLIA LEAF OIL"],
  itemType: ["ingredient"],
  status: [],
  casNo: ["68647-73-4"],
  officialJournalPublication: ["Y"],
};

it.each([{ status: [] }, { status: null }, { status: undefined }, { status: [""] }, { status: ["active"] }])(
  "accepts a blank or missing status as active for a reference lookup: $status",
  async ({ status }) => {
    mockRecords({ "102660": [{ ...teaTreeMetadata, status }] });
    await expect(fetchCosingRecord("102660")).resolves.toEqual({
      substanceId: "102660",
      inciName: "MELALEUCA ALTERNIFOLIA LEAF OIL",
      casNo: "68647-73-4",
      annexEntries: [],
      ecNo: null,
      functionName: [],
      otherNames: [],
    });
  },
);

it("accepts a blank status ingredient for a name lookup", async () => {
  mockRecords({
    "MELALEUCA ALTERNIFOLIA LEAF OIL": [
      teaTreeMetadata,
      {
        ...teaTreeMetadata,
        substanceId: ["96664"],
        inciName: ["MELALEUCA ALTERNIFOLIA FLOWER/LEAF/STEM OIL"],
        status: ["Active"],
      },
    ],
  });
  await expect(
    searchCosingByName("MELALEUCA ALTERNIFOLIA LEAF OIL"),
  ).resolves.toEqual(
    expect.objectContaining({
      substanceId: "102660",
      inciName: "MELALEUCA ALTERNIFOLIA LEAF OIL",
    }),
  );
});

it.each([{ status: ["Not Active"] }, { status: ["Inactive"] }, { status: ["Deleted"] }])(
  "still rejects an explicitly inactive status for reference and name lookups: $status",
  async ({ status }) => {
    mockRecords({
      "102660": [{ ...teaTreeMetadata, status }],
      "MELALEUCA ALTERNIFOLIA LEAF OIL": [{ ...teaTreeMetadata, status }],
    });
    await expect(fetchCosingRecord("102660")).rejects.toThrow(
      "Active CosIng ingredient not found uniquely",
    );
    await expect(
      searchCosingByName("MELALEUCA ALTERNIFOLIA LEAF OIL"),
    ).rejects.toThrow(noExactMatch);
  },
);

it("prefers the explicitly active match when a blank-status match shares the name", async () => {
  mockRecords({
    "MELALEUCA ALTERNIFOLIA LEAF OIL": [
      teaTreeMetadata,
      { ...teaTreeMetadata, substanceId: ["102661"], status: ["Active"] },
    ],
  });
  await expect(
    searchCosingByName("MELALEUCA ALTERNIFOLIA LEAF OIL"),
  ).resolves.toEqual(expect.objectContaining({ substanceId: "102661" }));
});

it("prefers the explicitly active record when a reference returns active and blank-status rows", async () => {
  mockRecords({
    "102660": [
      { ...teaTreeMetadata, casNo: [] },
      { ...teaTreeMetadata, status: ["Active"] },
    ],
  });
  await expect(fetchCosingRecord("102660")).resolves.toEqual(
    expect.objectContaining({ substanceId: "102660", casNo: "68647-73-4" }),
  );
});

it("keeps distinct blank-status matches ambiguous for a name lookup", async () => {
  mockRecords({
    "MELALEUCA ALTERNIFOLIA LEAF OIL": [
      teaTreeMetadata,
      { ...teaTreeMetadata, substanceId: ["102661"] },
    ],
  });
  await expect(
    searchCosingByName("MELALEUCA ALTERNIFOLIA LEAF OIL"),
  ).rejects.toThrow(noExactMatch);
});

it("fetches all linked annex substances together and preserves conditions", async () => {
  const queries: unknown[] = [];
  const metadata = { ...teaTreeMetadata, substanceId: ["123"], inciName: ["METHYLISOTHIAZOLINONE"], casNo: ["2682-20-4"], cosmeticRestriction: "V/57\r\nV/39\r\nV/57", identifiedIngredient: ["28785", "31073"] };
  vi.stubGlobal("fetch", vi.fn(async (_url: unknown, options?: RequestInit) => {
    if (!options?.body) return { ok: true, json: async () => ({ euSearchApiKey: "test-key" }) };
    const query = await requestQuery([_url, options]);
    queries.push(query.bool.must[0]);
    const rows = query.bool.must[0].terms ? [
      { itemType: ["substance"], substanceId: ["28785"], annexNo: ["V"], refNo: ["57"], maximumConcentration: ["0,0015 % Rinse-off products"], productTypeBodyParts: ["Rinse-off"], wordingOfConditions: ["Avoid eyes"], other: ["Avoid eyes", "Labelling"], otherRestrictions: ["<empty>"] },
      { itemType: ["substance"], substanceId: ["31073"], annexNo: ["V"], refNo: ["39"] },
    ] : [metadata];
    return { ok: true, json: async () => ({ results: rows.map((metadata) => ({ metadata })) }) };
  }));
  const record = await fetchCosingRecord("123");
  expect(queries).toEqual([{ term: { substanceId: "123" } }, { terms: { substanceId: ["28785", "31073"] } }]);
  expect(record.annexEntries).toEqual([
    { annex: "V", referenceNo: "57", maxConcentration: "0,0015 % Rinse-off products", productTypes: "Rinse-off", conditions: "Avoid eyes\nLabelling" },
    { annex: "V", referenceNo: "39", maxConcentration: null, productTypes: null, conditions: null },
  ]);
});

it("fills an empty ingredient CAS from its linked annex substance", async () => {
  vi.stubGlobal("fetch", vi.fn(async (_url: unknown, options?: RequestInit) => {
    if (!options?.body) return { ok: true, json: async () => ({ euSearchApiKey: "test-key" }) };
    const query = await requestQuery([_url, options]);
    const metadata = query.bool.must[0].terms
      ? { itemType: ["substance"], substanceId: ["29656"], annexNo: ["II"], refNo: ["371"], casNo: ["70-30-4"] }
      : { itemType: ["ingredient"], substanceId: ["123"], inciName: ["HEXACHLOROPHENE"], cosmeticRestriction: "II/371", identifiedIngredient: ["29656"], casNo: [] };
    return { ok: true, json: async () => ({ results: [{ metadata }] }) };
  }));
  expect(await fetchCosingRecord("123")).toEqual(expect.objectContaining({ casNo: "70-30-4", annexEntries: [expect.objectContaining({ annex: "II", referenceNo: "371" })] }));
});
