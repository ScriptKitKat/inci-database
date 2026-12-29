import { beforeEach, describe, expect, it, vi } from "vitest";
import { autoVerifyCosing } from "./actions";

const mocks = vi.hoisted(() => ({
  requireCurator: vi.fn(),
  fetchCosingRecord: vi.fn(),
  searchCosingByName: vi.fn(),
  rpc: vi.fn(),
  from: vi.fn(),
  revalidatePath: vi.fn(),
}));

vi.mock("server-only", () => ({}));
vi.mock("next/cache", () => ({ revalidatePath: mocks.revalidatePath }));
vi.mock("next/navigation", () => ({ redirect: vi.fn() }));
vi.mock("@/lib/server/session", () => ({
  requireCurator: mocks.requireCurator,
  sessionClient: vi.fn(),
}));
vi.mock("@/lib/server/cosing", () => ({
  fetchCosingRecord: mocks.fetchCosingRecord,
  searchCosingByName: mocks.searchCosingByName,
}));

const substanceName = "2-Ethylhexyl 4-methoxycinnamate / Octinoxate";
const canonicalName = "ETHYLHEXYL METHOXYCINNAMATE";
const ingredientRecord = {
  substanceId: "33886",
  inciName: canonicalName,
  casNo: null,
  ecNo: null,
  annexEntries: [{ annex: "VI", referenceNo: "12", maxConcentration: "10%", productTypes: null, conditions: null }],
  functionName: ["UV FILTER"],
  otherNames: [substanceName, "octinoxate"],
};
const resolvedRecord = {
  ...ingredientRecord,
  resolvedFromSubstanceRef: "28816",
};

function setupDb(options: {
  name?: string;
  ref?: string | null;
  updateError?: string;
  applyError?: string;
  otherIngredients?: Record<string, unknown>[];
} = {}) {
  const ingredient = {
    id: "ingredient-id",
    inci_name: options.name ?? substanceName,
    cosing_ref_no: options.ref ?? null,
    cas_no: "5466-77-3",
    ec_no: "226-775-7",
    verified_at: null,
    ingredient_sources: [],
  };
  const tables: Record<string, Record<string, unknown>[]> = {
    ingredients: [ingredient, ...(options.otherIngredients ?? [])],
    sources: [],
    audit_log: [],
  };
  mocks.from.mockImplementation((table: string) => {
    const query = {
      select: () => query,
      is: () => query,
      eq: () => query,
      order: () => query,
      range: async (start: number, end: number) => ({
        data: tables[table].slice(start, end + 1),
        error: null,
      }),
    };
    return query;
  });
  mocks.rpc.mockImplementation(async (name: string) => {
    const message =
      name === "update_ingredient" ? options.updateError : options.applyError;
    return { data: null, error: message ? { message } : null };
  });
  mocks.requireCurator.mockResolvedValue({
    client: { from: mocks.from, rpc: mocks.rpc },
  });
  mocks.fetchCosingRecord.mockResolvedValue({
    ...resolvedRecord,
    otherNames: [...resolvedRecord.otherNames],
  });
  return ingredient;
}

describe("autoVerifyCosing substance resolution", () => {
  beforeEach(() => vi.clearAllMocks());

  it("renames a substance name before applying the canonical ingredient record", async () => {
    setupDb();
    const result = await autoVerifyCosing("ingredient-id", "28816");
    expect(mocks.rpc).toHaveBeenNthCalledWith(1, "update_ingredient", {
      p_id: "ingredient-id",
      p_inci_name: canonicalName,
      p_cosing_ref_no: null,
      p_cas_no: "5466-77-3",
      p_ec_no: "226-775-7",
    });
    expect(mocks.rpc).toHaveBeenNthCalledWith(2, "apply_cosing_verification", {
      p_id: "ingredient-id",
      p_record: ingredientRecord,
    });
    expect(mocks.rpc.mock.calls[1][1].p_record).not.toHaveProperty(
      "resolvedFromSubstanceRef",
    );
    expect(result).toEqual({ message: "1 ingredient(s) verified with CosIng" });
  });

  it("replaces a stored substance ref while preserving the canonical name and identifiers", async () => {
    setupDb({ name: canonicalName, ref: " 28816 " });
    await autoVerifyCosing("ingredient-id");
    expect(mocks.fetchCosingRecord).toHaveBeenCalledWith("28816");
    expect(mocks.rpc).toHaveBeenNthCalledWith(1, "update_ingredient", {
      p_id: "ingredient-id",
      p_inci_name: canonicalName,
      p_cosing_ref_no: "33886",
      p_cas_no: "5466-77-3",
      p_ec_no: "226-775-7",
    });
    expect(mocks.rpc).toHaveBeenNthCalledWith(2, "apply_cosing_verification", {
      p_id: "ingredient-id",
      p_record: expect.objectContaining({ substanceId: "33886" }),
    });
  });

  it("combines a rename and stored substance ref replacement in one update", async () => {
    setupDb({ ref: "28816" });
    await autoVerifyCosing("ingredient-id");
    expect(mocks.rpc).toHaveBeenNthCalledWith(
      1,
      "update_ingredient",
      expect.objectContaining({
        p_inci_name: canonicalName,
        p_cosing_ref_no: "33886",
      }),
    );
    expect(mocks.rpc).toHaveBeenCalledTimes(2);
  });

  it("keeps direct ingredient verification unchanged without updating the ingredient", async () => {
    setupDb({ name: canonicalName, ref: "33886" });
    mocks.fetchCosingRecord.mockResolvedValue(ingredientRecord);
    await autoVerifyCosing("ingredient-id");
    expect(mocks.rpc).toHaveBeenCalledTimes(1);
    expect(mocks.rpc).toHaveBeenCalledWith("apply_cosing_verification", {
      p_id: "ingredient-id",
      p_record: ingredientRecord,
    });
  });

  it("rejects names matching neither the canonical name nor substance aliases", async () => {
    setupDb({ name: "UNRELATED" });
    const result = await autoVerifyCosing("ingredient-id", "28816");
    expect(result).toEqual({
      error: "0 verified. UNRELATED: CosIng INCI name does not match",
    });
    expect(mocks.rpc).not.toHaveBeenCalled();
  });

  it("does not accept an alias match for direct ingredient refs", async () => {
    setupDb();
    mocks.fetchCosingRecord.mockResolvedValue(ingredientRecord);
    const result = await autoVerifyCosing("ingredient-id", "33886");
    expect(result.error).toContain("CosIng INCI name does not match");
    expect(mocks.rpc).not.toHaveBeenCalled();
  });

  it("surfaces a canonical name conflict without applying verification", async () => {
    const error = `Ingredient "${canonicalName}" already exists`;
    setupDb({ updateError: error });
    const result = await autoVerifyCosing("ingredient-id", "28816");
    expect(result).toEqual({ error: `0 verified. ${substanceName}: ${error}` });
    expect(mocks.rpc).toHaveBeenCalledTimes(1);
  });

  it("preserves an unrelated stored ref and surfaces the existing mismatch error", async () => {
    setupDb({ ref: "12345", applyError: "CosIng reference mismatch" });
    const result = await autoVerifyCosing("ingredient-id", "28816");
    expect(mocks.rpc).toHaveBeenNthCalledWith(
      1,
      "update_ingredient",
      expect.objectContaining({ p_cosing_ref_no: "12345" }),
    );
    expect(result.error).toContain("CosIng reference mismatch");
  });

  it("matches the current name before filtering aliases owned by other ingredients", async () => {
    setupDb({
      otherIngredients: [{ id: "other-id", inci_name: substanceName }],
    });
    const result = await autoVerifyCosing("ingredient-id", "28816");
    expect(result).toEqual({ message: "1 ingredient(s) verified with CosIng" });
    expect(mocks.rpc).toHaveBeenNthCalledWith(2, "apply_cosing_verification", {
      p_id: "ingredient-id",
      p_record: expect.objectContaining({ otherNames: ["octinoxate"] }),
    });
  });
});

describe("autoVerifyCosing name lookup", () => {
  beforeEach(() => vi.clearAllMocks());

  it.each(["single", "bulk"])(
    "verifies by name without a ref in a %s run",
    async (mode) => {
      const name = "Camellia Sinensis Leaf Water";
      setupDb({ name });
      const record = {
        substanceId: "55223",
        inciName: "CAMELLIA SINENSIS LEAF WATER",
        casNo: null,
        ecNo: null,
        functionName: [],
        otherNames: [],
      };
      mocks.searchCosingByName.mockResolvedValueOnce(record);
      const result = await autoVerifyCosing(
        mode === "single" ? "ingredient-id" : undefined,
      );
      expect(mocks.searchCosingByName).toHaveBeenCalledWith(name);
      expect(mocks.fetchCosingRecord).not.toHaveBeenCalled();
      expect(mocks.rpc).toHaveBeenCalledTimes(1);
      expect(mocks.rpc).toHaveBeenCalledWith("apply_cosing_verification", {
        p_id: "ingredient-id",
        p_record: record,
      });
      expect(result).toEqual({ message: "1 ingredient(s) verified with CosIng" });
    },
  );

  it.each(["single", "bulk"])(
    "reports a failed name lookup in a %s run",
    async (mode) => {
      setupDb({ name: "Unknown" });
      const message =
        "No exact active CosIng match found; enter a CosIng reference or URL";
      mocks.searchCosingByName.mockRejectedValueOnce(new Error(message));
      const result = await autoVerifyCosing(
        mode === "single" ? "ingredient-id" : undefined,
      );
      expect(mocks.searchCosingByName).toHaveBeenCalledWith("Unknown");
      expect(mocks.fetchCosingRecord).not.toHaveBeenCalled();
      expect(mocks.rpc).not.toHaveBeenCalled();
      expect(result).toEqual({ error: `0 verified. Unknown: ${message}` });
    },
  );

  it("renames an exact substance name found without a reference", async () => {
    setupDb();
    mocks.searchCosingByName.mockResolvedValueOnce({
      ...resolvedRecord,
      otherNames: [...resolvedRecord.otherNames],
    });
    const result = await autoVerifyCosing("ingredient-id");
    expect(mocks.searchCosingByName).toHaveBeenCalledWith(substanceName);
    expect(mocks.rpc).toHaveBeenNthCalledWith(1, "update_ingredient", {
      p_id: "ingredient-id",
      p_inci_name: canonicalName,
      p_cosing_ref_no: null,
      p_cas_no: "5466-77-3",
      p_ec_no: "226-775-7",
    });
    expect(mocks.rpc).toHaveBeenNthCalledWith(2, "apply_cosing_verification", {
      p_id: "ingredient-id",
      p_record: ingredientRecord,
    });
    expect(result).toEqual({ message: "1 ingredient(s) verified with CosIng" });
  });
});

describe("autoVerifyCosing parenthetical common names", () => {
  const name = "Theobroma Cacao(Cocoa) Extract";
  const canonical = "THEOBROMA CACAO EXTRACT";
  const record = {
    substanceId: "55226",
    inciName: canonical,
    casNo: null,
    ecNo: null,
    functionName: [],
    otherNames: [],
  };

  beforeEach(() => vi.clearAllMocks());

  it.each([undefined, "55226"])(
    "renames and saves the original name as an alias with reference %s",
    async (reference) => {
      setupDb({ name });
      if (reference) {
        mocks.fetchCosingRecord.mockResolvedValueOnce(record);
      } else {
        mocks.searchCosingByName.mockResolvedValueOnce({
          ...record,
          otherNames: [name, canonical, name],
        });
      }
      const result = await autoVerifyCosing("ingredient-id", reference);
      if (reference) {
        expect(mocks.fetchCosingRecord).toHaveBeenCalledWith(reference);
        expect(mocks.searchCosingByName).not.toHaveBeenCalled();
      } else {
        expect(mocks.searchCosingByName).toHaveBeenCalledWith(name);
        expect(mocks.fetchCosingRecord).not.toHaveBeenCalled();
      }
      expect(mocks.rpc).toHaveBeenNthCalledWith(1, "update_ingredient", {
        p_id: "ingredient-id",
        p_inci_name: canonical,
        p_cosing_ref_no: null,
        p_cas_no: "5466-77-3",
        p_ec_no: "226-775-7",
      });
      expect(mocks.rpc).toHaveBeenNthCalledWith(2, "apply_cosing_verification", {
        p_id: "ingredient-id",
        p_record: { ...record, otherNames: [name] },
      });
      expect(mocks.rpc).toHaveBeenCalledTimes(2);
      expect(result).toEqual({ message: "1 ingredient(s) verified with CosIng" });
    },
  );

  it("combines a parenthetical rename with stored substance ref replacement", async () => {
    setupDb({ name, ref: "55227" });
    mocks.fetchCosingRecord.mockResolvedValueOnce({
      ...record,
      resolvedFromSubstanceRef: "55227",
    });
    const result = await autoVerifyCosing("ingredient-id");
    expect(mocks.rpc).toHaveBeenNthCalledWith(
      1,
      "update_ingredient",
      expect.objectContaining({
        p_inci_name: canonical,
        p_cosing_ref_no: "55226",
      }),
    );
    expect(mocks.rpc).toHaveBeenNthCalledWith(2, "apply_cosing_verification", {
      p_id: "ingredient-id",
      p_record: { ...record, otherNames: [name] },
    });
    expect(mocks.rpc).toHaveBeenCalledTimes(2);
    expect(result).toEqual({ message: "1 ingredient(s) verified with CosIng" });
  });

  it("filters the original parenthetical alias when another active ingredient owns it", async () => {
    setupDb({
      name,
      otherIngredients: [{ id: "other-id", inci_name: name }],
    });
    mocks.fetchCosingRecord.mockResolvedValueOnce(record);
    const result = await autoVerifyCosing("ingredient-id", "55226");
    expect(mocks.rpc).toHaveBeenNthCalledWith(2, "apply_cosing_verification", {
      p_id: "ingredient-id",
      p_record: record,
    });
    expect(result).toEqual({ message: "1 ingredient(s) verified with CosIng" });
  });

  it("surfaces a canonical name conflict before applying parenthetical verification", async () => {
    const error = `Ingredient "${canonical}" already exists`;
    setupDb({ name, updateError: error });
    mocks.fetchCosingRecord.mockResolvedValueOnce(record);
    const result = await autoVerifyCosing("ingredient-id", "55226");
    expect(result).toEqual({ error: `0 verified. ${name}: ${error}` });
    expect(mocks.rpc).toHaveBeenCalledTimes(1);
  });
});
