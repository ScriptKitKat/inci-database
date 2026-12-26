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
    .mockResolvedValueOnce({ ok: true, json: async () => ({ results: [] }) });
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
  expect(fetcher).toHaveBeenCalledTimes(3);
  await expect(fetchCosingRecord("invalid")).rejects.toThrow(
    "Invalid CosIng reference",
  );
  expect(fetcher).toHaveBeenCalledTimes(3);
});
