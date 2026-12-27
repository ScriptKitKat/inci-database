"use client";
import type { DraftDetailData } from "@/lib/shared/detail-data";
import { DraftEditor } from "@/components/DraftEditor";

import { ingredientDisplayName } from "@/lib/shared/workspace";
import Link from "next/link";
export function DraftsWorkspace({
  data,
  id,
}: {
  data: DraftDetailData;
  id: string;
}) {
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
  return null;
}
