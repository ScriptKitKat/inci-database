"use client";
import { useId, useState } from "react";
import type { Brand, BrandChoice } from "@/lib/shared/types";
import { brandMatches } from "@/lib/shared/workspace";
export function BrandPicker({
  brands,
  value,
  onChange,
}: {
  brands: Brand[];
  value: BrandChoice | null;
  onChange: (choice: BrandChoice) => void;
}) {
  const [query, setQuery] = useState("");
  const [open, setOpen] = useState(false);
  const id = useId();
  const { matches, canCreate } = brandMatches(brands, query);
  const selected =
    value?.name ?? brands.find((b) => b.id === value?.id)?.name ?? "";
  return (
    <div
      className="picker"
      onBlur={(event) => {
        if (!event.currentTarget.contains(event.relatedTarget)) setOpen(false);
      }}
    >
      <input
        aria-label="Brand"
        role="combobox"
        aria-expanded={open}
        aria-controls={id}
        value={open ? query : selected}
        placeholder="Search brands…"
        onFocus={() => {
          setQuery("");
          setOpen(true);
        }}
        onChange={(event) => {
          setQuery(event.target.value);
          setOpen(true);
        }}
        onKeyDown={(event) => {
          if (event.key === "Escape") setOpen(false);
          if (event.key === "Enter" && open) {
            event.preventDefault();
            const exact = matches.find(
              (b) => b.name.toLowerCase() === query.trim().toLowerCase(),
            );
            if (exact) {
              onChange({ id: exact.id });
              setOpen(false);
            }
          }
        }}
      />
      {open && (
        <div id={id} role="listbox" className="options">
          {matches.map((brand) => (
            <button
              type="button"
              role="option"
              aria-selected={value?.id === brand.id}
              key={brand.id}
              onClick={() => {
                onChange({ id: brand.id });
                setOpen(false);
              }}
            >
              {brand.name}
            </button>
          ))}
          {canCreate && (
            <button
              type="button"
              onClick={() => {
                onChange({ name: query.trim() });
                setOpen(false);
              }}
            >
              + Create &quot;{query.trim()}&quot;
            </button>
          )}
        </div>
      )}
      {value?.name && <small>New brand will be created when saved.</small>}
    </div>
  );
}
