"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { requireCurator, sessionClient } from "@/lib/server/session";
import { isCurator, instantAllowed } from "@/lib/shared/workspace";
import { rpcNames, type Result, type RpcName } from "@/lib/shared/types";

export async function signIn(form: FormData) {
  const client = await sessionClient();
  const { data, error } = await client.auth.signInWithPassword({
    email: String(form.get("email")),
    password: String(form.get("password")),
  });
  if (error) redirect("/login?error=1");
  if (!isCurator(data.user)) {
    await client.auth.signOut();
    redirect("/login?unauthorized=1");
  }
  redirect("/submissions");
}
export async function signOut() {
  const { client } = await requireCurator();
  await client.auth.signOut();
  redirect("/login");
}
export async function callRpc(
  name: RpcName,
  params: Record<string, unknown>,
): Promise<Result> {
  const { client } = await requireCurator();
  if (!rpcNames.includes(name)) return { error: "Unknown curator action" };
  if (name === "approve_submission") {
    const plan = await client.rpc("prepare_submission_photos", {
      p_id: params.p_id,
    });
    if (plan.error) return { error: plan.error.message };
    for (const photo of plan.data) {
      const copied = await client.storage
        .from(photo.source_bucket)
        .copy(photo.source_path, photo.destination_path, {
          destinationBucket: photo.destination_bucket,
        });
      if (copied.error && copied.error.statusCode !== "409")
        return { error: copied.error.message };
    }
  }
  const { data, error } = await client.rpc(name, params);
  if (error) return { error: error.message };
  revalidatePath("/", "layout");
  return { data };
}
export async function runDrafts(
  ids: string[],
  background: boolean,
  limit?: number,
  sections?: string[],
): Promise<Result> {
  const { client } = await requireCurator();
  if (!background && !instantAllowed(ids))
    return { error: "Select 1–5 ingredients for instant drafts" };
  if (sections && sections.length === 0)
    return { error: "Choose at least one draft section" };
  const body = {
    ...(ids.length ? { ingredient_ids: ids } : { draft_limit: limit ?? 25 }),
    ...(sections ? { sections } : {}),
  };
  const { data, error } = await client.functions.invoke(
    background ? "dispatch-draft-batch" : "draft-ingredient",
    { body },
  );
  if (error) return { error: error.message };
  revalidatePath("/", "layout");
  const failures = Array.isArray(data?.results)
    ? data.results.filter((row: { error?: string }) => row.error)
    : [];
  return {
    data,
    message: background
      ? "Background batch dispatched"
      : `${data?.results?.length - failures.length} draft(s) created.${failures.length ? ` ${failures.length} skipped: ${failures.map((row: { error: string }) => row.error).join("; ")}` : ""}`,
  };
}
async function dispatchWorker(
  client: Awaited<ReturnType<typeof requireCurator>>["client"],
): Promise<Result> {
  const { error } = await client.functions.invoke("dispatch-draft-batch", {
    body: { mode: "pipeline" },
  });
  return error
    ? { error: error.message }
    : {
        message: "Worker run dispatched. Results appear here once it finishes.",
      };
}
export async function runWorker(): Promise<Result> {
  const { client } = await requireCurator();
  return dispatchWorker(client);
}
export async function retryAndRunWorker(submissionId: string): Promise<Result> {
  const { client } = await requireCurator();
  const { error } = await client.rpc("retry_submission_job", {
    p_id: submissionId,
  });
  if (error) return { error: error.message };
  revalidatePath("/", "layout");
  return dispatchWorker(client);
}
export async function suggestVocabulary(): Promise<Result> {
  const { client } = await requireCurator();
  const { data, error } = await client.functions.invoke("draft-ingredient", {
    body: { mode: "vocabulary" },
  });
  return error ? { error: error.message } : { data };
}
