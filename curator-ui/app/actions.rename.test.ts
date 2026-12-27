import { beforeEach, describe, expect, it, vi } from "vitest";
import { renameIngredient } from "./actions";

const mocks = vi.hoisted(() => ({
  requireCurator: vi.fn(),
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
vi.mock("@/lib/server/cosing", () => ({ fetchCosingRecord: vi.fn() }));

type Row = Record<string, unknown>;

function setupDb(options: {
  aliases?: Row[];
  ingredients?: Row[];
  updateError?: string;
}) {
  const current = {
    inci_name: "niacinamide",
    cosing_ref_no: "12345",
    cas_no: "98-92-0",
    ec_no: "202-713-4",
  };
  const tables: Record<string, Row[]> = {
    ingredient_aliases: options.aliases ?? [],
    ingredients: options.ingredients ?? [],
  };
  mocks.rpc.mockImplementation(async (name: string) =>
    name === "update_ingredient" && options.updateError
      ? { data: null, error: { message: options.updateError } }
      : { data: null, error: null },
  );
  mocks.from.mockImplementation((table: string) => {
    const filters: ((row: Row) => boolean)[] = [];
    const query = {
      select: () => query,
      eq: (column: string, value: unknown) => {
        filters.push((row) => row[column] === value);
        return query;
      },
      neq: (column: string, value: unknown) => {
        filters.push((row) => row[column] !== value);
        return query;
      },
      is: () => query,
      order: () => query,
      maybeSingle: async () => ({ data: current, error: null }),
      range: async (start: number, end: number) => ({
        data: tables[table]
          .filter((row) => filters.every((f) => f(row)))
          .slice(start, end + 1),
        error: null,
      }),
    };
    return query;
  });
  mocks.requireCurator.mockResolvedValue({
    client: { rpc: mocks.rpc, from: mocks.from },
  });
}

describe("renameIngredient", () => {
  beforeEach(() => vi.clearAllMocks());

  it("updates the INCI name, keeps identifiers, and saves the old name as an alias", async () => {
    setupDb({});
    const result = await renameIngredient("niacinamide", " Nicotinamide ", true);
    expect(mocks.rpc).toHaveBeenNthCalledWith(1, "update_ingredient", {
      p_id: "niacinamide",
      p_inci_name: "Nicotinamide",
      p_cosing_ref_no: "12345",
      p_cas_no: "98-92-0",
      p_ec_no: "202-713-4",
    });
    expect(mocks.rpc).toHaveBeenNthCalledWith(2, "add_ingredient_alias", {
      p_ingredient_id: "niacinamide",
      p_alias: "niacinamide",
    });
    expect(result).toEqual({
      message: 'Renamed to Nicotinamide. Saved "niacinamide" as an alias.',
    });
    expect(mocks.revalidatePath).toHaveBeenCalledTimes(1);
  });

  it("does not add an alias when saving the previous name is off", async () => {
    setupDb({});
    await renameIngredient("niacinamide", "Nicotinamide", false);
    expect(mocks.rpc).toHaveBeenCalledTimes(1);
    expect(mocks.rpc).not.toHaveBeenCalledWith(
      "add_ingredient_alias",
      expect.anything(),
    );
  });

  it("does not add a duplicate alias for a case-only rename", async () => {
    setupDb({});
    const result = await renameIngredient("niacinamide", "NIACINAMIDE", true);
    expect(mocks.rpc).toHaveBeenCalledTimes(1);
    expect(mocks.rpc).toHaveBeenCalledWith(
      "update_ingredient",
      expect.objectContaining({ p_inci_name: "NIACINAMIDE" }),
    );
    expect(result).toEqual({ message: "Renamed to NIACINAMIDE." });
  });

  it("surfaces an update error without adding an alias", async () => {
    setupDb({ updateError: 'Ingredient "Retinol" already exists' });
    const result = await renameIngredient("niacinamide", "Retinol", true);
    expect(result).toEqual({ error: 'Ingredient "Retinol" already exists' });
    expect(mocks.rpc).toHaveBeenCalledTimes(1);
    expect(mocks.revalidatePath).not.toHaveBeenCalled();
  });

  it("keeps the rename and reports when another ingredient owns the old name", async () => {
    setupDb({
      aliases: [{ ingredient_id: "other", alias_normalized: "niacinamide" }],
    });
    const result = await renameIngredient("niacinamide", "Nicotinamide", true);
    expect(mocks.rpc).toHaveBeenCalledTimes(1);
    expect(result.message).toContain(
      'Did not save "niacinamide" as an alias because another ingredient already uses that name.',
    );
  });
});

