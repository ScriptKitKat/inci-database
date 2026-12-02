import "server-only";
import { serviceClient } from "@/lib/supabase";
import type { HistoryEntry, ProductAudit, UndoPlan } from "@/lib/types";

export const historyColumns = "id, action, actor, before, after, reason, created_at, undoes_id";

export async function withUndoPlans<T extends ProductAudit & { undoes_id: string | null }>(history: T[]): Promise<(T & HistoryEntry)[]> {
  if (!history.length) return [];
  const { data, error } = await serviceClient().rpc("preview_curator_undo", { p_audit_ids: history.map((entry) => entry.id) });
  if (error) throw error;
  const plans = new Map(((data || []) as UndoPlan[]).map((plan) => [plan.audit_id, plan]));
  return history.map((entry) => ({ ...entry, undo: plans.get(entry.id) || { audit_id: entry.id, ok: false, error: "Undo is unavailable for this entry.", changes: [] } }));
}
