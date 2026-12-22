import { curatorHandler, draftSections, ingredientIds } from "../_shared/curator.ts";
import {
  anthropicJson,
  proposalPromptFor,
  validateProposal,
  type Vocabulary,
} from "../_shared/proposal.ts";

Deno.serve(curatorHandler(async (body, { client }) => {
  const ids = body.mode === "vocabulary"
    ? null
    : ingredientIds(body.ingredient_ids, 5);
  const sections = ids === null ? undefined : draftSections(body.sections);
  const [tags, functions] = await Promise.all([
    client.from("tags").select("type,label"),
    client.from("functions").select("code,label,description"),
  ]);
  if (tags.error || functions.error) throw new Error("Vocabulary unavailable");
  const vocabulary = {
    tags: tags.data,
    functions: functions.data,
  } as Vocabulary;
  if (ids === null) {
    const suggestions = await anthropicJson(
      "Suggest a small set of useful skincare vocabulary additions missing from this vocabulary. Return a JSON array with kind=tag,type,label or kind=function,code,label,description. Never assign or publish anything. Vocabulary: " +
        JSON.stringify(vocabulary),
    );
    if (
      !Array.isArray(suggestions) ||
      suggestions.some((item) =>
        !item || !["tag", "function"].includes(item.kind) ||
        typeof item.label !== "string" || !item.label.trim() ||
        (item.kind === "tag"
          ? !["benefit", "concern", "allergen", "skin_type", "origin", "flag"]
            .includes(item.type)
          : typeof item.code !== "string" || !item.code.trim())
      )
    ) throw new Error("Invalid vocabulary suggestions");
    return { suggestions };
  }
  const verified = await client.from("ingredients").select("id,inci_name").not(
    "verified_at",
    "is",
    null,
  ).is("merged_into_id", null).order("inci_name").limit(500);
  if (verified.error) throw new Error("Verified ingredients unavailable");
  const results = await Promise.all(ids.map(async (id) => {
    try {
      const ingredient = await client.from("ingredients").select("*").eq(
        "id",
        id,
      ).not("verified_at", "is", null).is("merged_into_id", null).single();
      if (ingredient.error) {
        return {
          ingredient_id: id,
          error: "Verified active ingredient required",
        };
      }
      const sources = await client.from("ingredient_sources").select(
        "supports,sources(url,title)",
      ).eq("ingredient_id", id);
      if (sources.error) throw sources.error;
      const value = await anthropicJson(
        proposalPromptFor(sections) +
          JSON.stringify({
            ingredient: ingredient.data,
            sources: sources.data,
            vocabulary,
            verified_ingredients: verified.data.filter((row) => row.id !== id),
          }),
      );
      if (value === null) {
        return { ingredient_id: id, error: "No grounded proposal available" };
      }
      const proposal = validateProposal(
        value,
        vocabulary,
        id,
        verified.data,
        sections,
      );
      const created = await client.rpc("create_ingredient_draft", {
        p_ingredient_id: id,
        p_proposal: proposal,
      });
      if (created.error) throw created.error;
      const draft = await client.from("ingredient_drafts").select("*").eq(
        "id",
        created.data,
      ).single();
      if (draft.error) throw draft.error;
      return { ingredient_id: id, draft: draft.data };
    } catch {
      return { ingredient_id: id, error: "Draft could not be created" };
    }
  }));
  return { results };
}));
