import {
  batchInput,
  curatorHandler,
  ingredientIds,
  RequestError,
} from "./curator.ts";
import { validateProposal } from "./proposal.ts";

function assert(value: unknown) {
  if (!value) throw new Error("Assertion failed");
}
function rejects(action: () => unknown) {
  try {
    action();
  } catch {
    return;
  }
  throw new Error("Expected rejection");
}

Deno.test("curator handlers reject anonymous and ordinary users before action", async () => {
  const handler = curatorHandler(async () => {
    throw new Error("Action must not run");
  }, async () => {
    throw new RequestError(403, "Curator access required");
  });
  assert(
    (await handler(new Request("http://localhost", { method: "POST" })))
      .status === 401,
  );
  assert(
    (await handler(
      new Request("http://localhost", {
        method: "POST",
        headers: { Authorization: "Bearer ordinary" },
      }),
    )).status === 403,
  );
});
Deno.test("instant selection and batch limits are validated", () => {
  const id = "10000000-0000-0000-0000-000000000001";
  assert(ingredientIds([id], 5)[0] === id);
  for (const value of [[], ["bad"], Array(6).fill(id)]) {
    rejects(() => ingredientIds(value, 5));
  }
  for (const draft_limit of [0, 101, 1.5, "5"]) {
    rejects(() => batchInput({ draft_limit }));
  }
  assert(batchInput({ draft_limit: 5 }).limit === 5);
  assert(batchInput({ ingredient_ids: [id] }).ids?.[0] === id);
});
Deno.test("proposal requires sources and controlled vocabulary", () => {
  const vocabulary = {
    tags: [{ type: "benefit", label: "Hydrating" }],
    functions: [],
  };
  rejects(() =>
    validateProposal([{ kind: "summary", summary: "Claim" }], vocabulary)
  );
  rejects(() =>
    validateProposal([{
      kind: "function",
      code: "invented",
      label: "Invented",
      source_url: "https://example.test",
    }], vocabulary)
  );
  assert(
    validateProposal([{
      kind: "tag",
      type: "benefit",
      label: "Hydrating",
      source_url: "https://example.test",
    }], vocabulary).length === 1,
  );
});
