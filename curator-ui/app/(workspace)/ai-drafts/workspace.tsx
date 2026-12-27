"use client";
import { DraftEditor } from "@/components/DraftEditor";
import type { Snapshot } from "@/lib/shared/types";
import { ingredientDisplayName } from "@/lib/shared/workspace";
import Link from "next/link";
import { DraftsList } from "./list";
export function DraftsWorkspace({ data, id }: { data: Snapshot; id?: string }) {
  const pending = data.ingredient_drafts
    .filter((d) => d.status === "pending")
    .sort((a, b) => a.created_at.localeCompare(b.created_at));
  const selectedDraft = pending.find((draft) => draft.id === id);
  if (selectedDraft)
    return (
      <>
        <p>
          <Link href="/ai-drafts">← Back to AI Drafts</Link>
        </p>
        <span className="eyebrow">HUMAN JUDGMENT, AI ASSISTANCE</span>
        <h1>
          {ingredientDisplayName(
            data.ingredients.find((i) => i.id === selectedDraft.ingredient_id)
              ?.inci_name ?? "Draft",
          )}
        </h1>
        <DraftEditor draft={selectedDraft} data={data} />
      </>
    );
  return <DraftsList data={data} />;
}
