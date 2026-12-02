"use server";

import { requireCuratorSession } from "@/lib/auth";
import { validCuratorReason } from "@/lib/curator-cleanup";
import { validBulkRequest, type BulkItem, type BulkPreview, type BulkRequest } from "@/lib/curator-changes";
import { refreshCuratorPages } from "@/lib/refresh-curator";
import { serviceClient } from "@/lib/supabase";

function bulkFields(request: BulkRequest, actor: string, reason: string) {
  return { p_entity: request.entity, p_operation: request.operation, p_ids: request.ids, p_target: request.target, p_actor: actor, p_reason: reason.trim() };
}

export async function previewBulkAction(request: BulkRequest, reason: string): Promise<{ ok: true; preview: BulkPreview } | { ok: false; error: string }> {
  const session = await requireCuratorSession();
  if (!validBulkRequest(request)) return { ok: false, error: "Choose an action and between 1 and 100 items." };
  if (!validCuratorReason(reason)) return { ok: false, error: "Enter at least 10 characters." };
  const { data, error } = await serviceClient().rpc("preview_curator_bulk", bulkFields(request, session.displayName, reason));
  return error ? { ok: false, error: error.message } : { ok: true, preview: data as BulkPreview };
}

export async function applyBulkAction(request: BulkRequest, reason: string, confirmed: boolean, expected: BulkPreview["expected"] | null): Promise<{ ok: true; items: BulkItem[] } | { ok: false; error: string }> {
  const session = await requireCuratorSession();
  if (!validBulkRequest(request)) return { ok: false, error: "Choose an action and between 1 and 100 items." };
  if (!validCuratorReason(reason)) return { ok: false, error: "Enter at least 10 characters." };
  if (!confirmed || !expected) return { ok: false, error: "Preview and confirm the bulk change first." };
  const { data, error } = await serviceClient().rpc("apply_curator_bulk", { ...bulkFields(request, session.displayName, reason), p_expected: expected });
  if (error) return { ok: false, error: error.message };
  refreshCuratorPages();
  return { ok: true, items: (data as { items: BulkItem[] }).items };
}
