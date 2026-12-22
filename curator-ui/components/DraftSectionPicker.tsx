"use client";
import type { Snapshot } from "@/lib/shared/types";
import {
  draftSectionLabels,
  draftSections,
  missingDraftSections,
  type DraftSection,
} from "@/lib/shared/catalog";

export function DraftSectionPicker({
  value,
  onChange,
  data,
  ingredientId,
}: {
  value: DraftSection[];
  onChange: (sections: DraftSection[]) => void;
  data: Snapshot;
  ingredientId?: string;
}) {
  const toggle = (section: DraftSection) =>
    onChange(
      value.includes(section)
        ? value.filter((item) => item !== section)
        : draftSections.filter(
            (item) => item === section || value.includes(item),
          ),
    );
  return (
    <fieldset className="stack">
      <legend>Sections to draft</legend>
      <div className="row">
        {draftSections.map((section) => (
          <label className="check" key={section}>
            <input
              type="checkbox"
              checked={value.includes(section)}
              onChange={() => toggle(section)}
            />
            {draftSectionLabels[section]}
          </label>
        ))}
      </div>
      <div className="row">
        <button type="button" onClick={() => onChange([...draftSections])}>
          All
        </button>
        <button
          type="button"
          onClick={() => onChange(["summary", "quick_facts"])}
        >
          Overview only
        </button>
        <button type="button" onClick={() => onChange(["quick_facts"])}>
          Quick facts only
        </button>
        {ingredientId && (
          <button
            type="button"
            onClick={() => onChange(missingDraftSections(ingredientId, data))}
          >
            Missing only
          </button>
        )}
        <button type="button" onClick={() => onChange([])}>
          Clear
        </button>
      </div>
    </fieldset>
  );
}
