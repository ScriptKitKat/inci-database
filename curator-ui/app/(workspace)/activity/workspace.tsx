"use client";
import { useState } from "react";
import type { Snapshot } from "@/lib/shared/types";
import { ActivityTimeline } from "@/components/ActivityTimeline";
export function ActivityWorkspace({ data }: { data: Snapshot }) {
  const [type, setType] = useState("");
  return (
    <>
      <span className="eyebrow">THE CURATION RECORD</span>
      <h1>Activity</h1>
      <p className="lede">Every decision has a history.</p>
      <div className="toolbar">
        <label>
          Entity type
          <select
            aria-label="Entity type"
            value={type}
            onChange={(e) => setType(e.target.value)}
          >
            <option value="">All</option>
            {[
              "submission",
              "ingredient",
              "product",
              "brand",
              "ingredient_draft",
            ].map((t) => (
              <option key={t}>{t}</option>
            ))}
          </select>
        </label>
      </div>
      <ActivityTimeline data={data} entityType={type || undefined} />
    </>
  );
}
