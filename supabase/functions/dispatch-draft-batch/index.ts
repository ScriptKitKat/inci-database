import {
  batchInput,
  curatorHandler,
  RequestError,
  secret,
} from "../_shared/curator.ts";

Deno.serve(curatorHandler(async (body) => {
  const batch = batchInput(body);
  const repo = secret("GITHUB_REPO");
  if (!/^[\w.-]+\/[\w.-]+$/.test(repo)) {
    throw new RequestError(503, "Invalid repository configuration");
  }
  const headers = {
    Authorization: `Bearer ${secret("GITHUB_TOKEN")}`,
    Accept: "application/vnd.github+json",
    "X-GitHub-Api-Version": "2022-11-28",
    "Content-Type": "application/json",
  };
  const repository = await fetch(`https://api.github.com/repos/${repo}`, {
    headers,
  });
  if (!repository.ok) throw new RequestError(502, "Repository unavailable");
  const { default_branch } = await repository.json();
  if (typeof default_branch !== "string" || !default_branch) {
    throw new Error("Default branch unavailable");
  }
  const response = await fetch(
    `https://api.github.com/repos/${repo}/actions/workflows/submission-pipeline.yml/dispatches`,
    {
      method: "POST",
      headers,
      body: JSON.stringify({
        ref: default_branch,
        inputs: batch.mode === "pipeline"
          ? {
            mode: "pipeline",
            ingredient_ids: "",
            draft_limit: "",
            draft_sections: "",
          }
          : {
            mode: "drafts",
            ingredient_ids: batch.ids?.join(",") ?? "",
            draft_limit: batch.limit === undefined ? "" : String(batch.limit),
            draft_sections: batch.sections?.join(",") ?? "",
          },
      }),
    },
  );
  if (response.status !== 204) {
    throw new RequestError(502, "Batch dispatch failed");
  }
  return { accepted: true, dispatched: true };
}));
