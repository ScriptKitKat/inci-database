"use server";

import { requireCuratorSession } from "@/lib/auth";
import { validCuratorReason } from "@/lib/curator-cleanup";
import { refreshCuratorPages } from "@/lib/refresh-curator";
import { serviceClient } from "@/lib/supabase";

export async function undoChangeAction(auditId: string, reason: string, confirmed: boolean): Promise<{ ok: boolean; error?: string }> {
  const session = await requireCuratorSession();
  if (!validCuratorReason(reason)) return { ok: false, error: "Enter at least 10 characters." };
  if (!confirmed) return { ok: false, error: "Confirm the undo first." };
  const { error } = await serviceClient().rpc("undo_curator_change", { p_audit_id: auditId, p_actor: session.displayName, p_reason: reason.trim() });
  if (error) return { ok: false, error: error.message };
  refreshCuratorPages();
  return { ok: true };
}
