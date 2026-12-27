"use client";
import { approveSubmissionDraft } from "@/app/actions";
import { createSubmissionDraft } from "@/lib/shared/submission-draft/controller";
import type { SubmissionDraft } from "@/lib/shared/submission-draft/payload";
import { useRouter } from "next/navigation";
import { useEffect, useState, useSyncExternalStore } from "react";

export function useSubmissionDraft(id: string, initial: SubmissionDraft) {
  const router = useRouter();
  const [controller] = useState(() =>
    createSubmissionDraft(id, initial, async (batch, approve) => {
      if (approve) return approveSubmissionDraft(id, batch);
      const body = JSON.stringify(batch);
      if (new TextEncoder().encode(body).length > 60000)
        return { error: "Draft exceeds the browser save limit" };
      const response = await fetch(`/api/submissions/${id}/draft`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body,
        keepalive: true,
      });
      if (response.redirected)
        return { error: "Sign in again to save your draft" };
      const result = await response.json();
      if (response.ok && !result.error) router.refresh();
      return response.ok
        ? result
        : { error: result.error ?? "Could not save draft" };
    }),
  );
  const state = useSyncExternalStore(
    controller.subscribe,
    controller.getSnapshot,
    controller.getSnapshot,
  );
  useEffect(() => {
    controller.refresh(initial);
  }, [controller, initial]);
  useEffect(() => {
    controller.restore();
    const flush = () => {
      void controller.flush();
    };
    const hidden = () => {
      if (document.visibilityState === "hidden") flush();
    };
    window.addEventListener("pagehide", flush);
    document.addEventListener("visibilitychange", hidden);
    return () => {
      window.removeEventListener("pagehide", flush);
      document.removeEventListener("visibilitychange", hidden);
      flush();
    };
  }, [controller]);
  return { ...state, update: controller.update, flush: controller.flush };
}
