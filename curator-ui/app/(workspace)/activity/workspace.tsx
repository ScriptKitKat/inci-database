"use client";
import { ActivityTimeline } from "@/components/ActivityTimeline";
import type { SectionData } from "@/lib/shared/section-data";
import { useState } from "react";
export function ActivityWorkspace({ data }: { data: SectionData<"activity"> }) {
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
            {[...new Set(data.audit_log.map((a) => a.entity_type))]
              .sort()
              .map((t) => (
                <option key={t}>{t}</option>
              ))}
          </select>
        </label>
      </div>
      <ActivityTimeline data={data} entityType={type || undefined} />
    </>
  );
}
