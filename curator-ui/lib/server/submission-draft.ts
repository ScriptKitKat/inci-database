import "server-only";
import { requireCurator } from "./session";
import { parseDraftBatch } from "../shared/submission-draft/payload";
import type { Result } from "../shared/types";

export async function persistSubmissionDraft(
  id: string,
  payload: unknown,
  approve = false,
): Promise<Result> {
  const { client } = await requireCurator();
  const batch = parseDraftBatch(payload);
  if (approve) {
    const plan = await client.rpc("prepare_submission_photos", { p_id: id });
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
  const { data, error } = await client.rpc("save_submission_draft", {
    p_id: id,
    p_client_id: batch.clientId,
    p_revision: batch.revision,
    p_draft: batch.draft,
    p_approve: approve,
  });
  return error ? { error: error.message } : { data };
}
