import type { Result } from "../types";
import {
  parseDraftBatch,
  type DraftBatch,
  type SubmissionDraft,
} from "./payload";

type Snapshot = {
  draft: SubmissionDraft;
  dirty: boolean;
  saving: boolean;
  approving: boolean;
  error: string;
};
type Send = (batch: DraftBatch, approve: boolean) => Promise<Result>;
export function createSubmissionDraft(
  id: string,
  initial: SubmissionDraft,
  send: Send,
) {
  let clientId = crypto.randomUUID();
  let revision = 0;
  let savedRevision = 0;
  let inFlight: Promise<boolean> | null = null;
  let snapshot: Snapshot = {
    draft: initial,
    dirty: false,
    saving: false,
    approving: false,
    error: "",
  };
  const listeners = new Set<() => void>();
  const key = `submission-draft:${id}`;
  const emit = (change: Partial<Snapshot>) => {
    snapshot = { ...snapshot, ...change, dirty: revision > savedRevision };
    listeners.forEach((listener) => listener());
  };
  const batch = (): DraftBatch => ({
    clientId,
    revision,
    draft: snapshot.draft,
  });
  const remember = () => {
    try {
      window.localStorage.setItem(key, JSON.stringify(batch()));
    } catch {}
  };
  const flush = (approve = false): Promise<boolean> => {
    if (inFlight) {
      const approving = snapshot.approving;
      return inFlight.then((ok) => (ok ? flush(approve && !approving) : false));
    }
    if (!approve && revision === savedRevision) return Promise.resolve(true);
    const pending = batch();
    emit({ saving: true, approving: approve, error: "" });
    inFlight = Promise.resolve()
      .then(() => send(pending, approve))
      .then((result) => {
        if (result.error) throw new Error(result.error);
        savedRevision = pending.revision;
        if (revision === savedRevision) {
          try {
            window.localStorage.removeItem(key);
          } catch {}
        }
        return true;
      })
      .catch((error: unknown) => {
        emit({
          error:
            error instanceof Error ? error.message : "Could not save draft",
        });
        return false;
      })
      .then((ok) => {
        inFlight = null;
        emit({ saving: false, approving: false });
        return ok;
      });
    return inFlight.then((ok) =>
      ok && revision > savedRevision ? flush() : ok,
    );
  };
  return {
    getSnapshot: () => snapshot,
    subscribe: (listener: () => void) => {
      listeners.add(listener);
      return () => {
        listeners.delete(listener);
      };
    },
    update: (draft: SubmissionDraft) => {
      if (
        snapshot.approving ||
        JSON.stringify(draft) === JSON.stringify(snapshot.draft)
      )
        return;
      revision++;
      emit({ draft, error: "" });
      remember();
    },
    restore: () => {
      if (revision !== 0) return;
      try {
        const stored = window.localStorage.getItem(key);
        if (!stored) return;
        const recovered = parseDraftBatch(JSON.parse(stored));
        clientId = recovered.clientId;
        revision = recovered.revision;
        emit({ draft: recovered.draft });
      } catch {}
    },
    refresh: (draft: SubmissionDraft) => {
      if (revision === savedRevision && !inFlight) emit({ draft });
    },
    flush,
  };
}
