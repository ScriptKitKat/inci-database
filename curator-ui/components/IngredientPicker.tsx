"use client";
import type { Ingredient, Snapshot } from "@/lib/shared/types";
import {
  ingredientAliasGroups,
  ingredientAliases,
  ingredientDisplayName,
  searchIngredients,
} from "@/lib/shared/workspace";
import { useId, useState } from "react";
export function IngredientPicker({
  data,
  value,
  onChange,
  exclude,
  eligible,
  label = "Link to ingredient…",
  disabled = false,
}: {
  data: Pick<Snapshot, "ingredients" | "ingredient_aliases">;
  value: string | null;
  onChange: (id: string | null) => void;
  exclude?: string;
  eligible?: (ingredient: Ingredient) => boolean;
  label?: string;
  disabled?: boolean;
}) {
  const [query, setQuery] = useState("");
  const [open, setOpen] = useState(false);
  const [active, setActive] = useState(0);
  const id = useId();
  const rows = searchIngredients(
    data.ingredients,
    data.ingredient_aliases,
    query,
    exclude,
  )
    .filter((i) => !eligible || eligible(i))
    .slice(0, 50);
  const aliasGroups = ingredientAliasGroups(data.ingredient_aliases);
  const selected = data.ingredients.find((i) => i.id === value);
  return (
    <div
      className="picker"
      onBlur={(event) => {
        if (!event.currentTarget.contains(event.relatedTarget)) setOpen(false);
      }}
    >
      <input
        aria-label={label}
        role="combobox"
        aria-expanded={open}
        aria-controls={id}
        aria-autocomplete="list"
        aria-activedescendant={
          open && rows[active] ? `${id}-${active}` : undefined
        }
        value={open ? query : ingredientDisplayName(selected?.inci_name ?? "")}
        placeholder={label}
        disabled={disabled}
        onFocus={() => {
          setQuery("");
          setOpen(true);
        }}
        onChange={(event) => {
          setQuery(event.target.value);
          setActive(0);
          setOpen(true);
        }}
        onKeyDown={(event) => {
          if (event.key === "Escape") setOpen(false);
          if (event.key === "ArrowDown") {
            event.preventDefault();
            setActive(Math.min(active + 1, rows.length - 1));
          }
          if (event.key === "ArrowUp") {
            event.preventDefault();
            setActive(Math.max(active - 1, 0));
          }
          if (event.key === "Enter" && open) {
            event.preventDefault();
            if (rows[active]) onChange(rows[active].id);
            setOpen(false);
          }
        }}
      />
      {open && (
        <div className="options" id={id} role="listbox">
          <button
            type="button"
            role="option"
            aria-selected={!value}
            onClick={() => {
              onChange(null);
              setOpen(false);
            }}
          >
            Unlinked
          </button>
          {rows.map((row, index) => (
            <button
              id={`${id}-${index}`}
              type="button"
              role="option"
              aria-selected={value === row.id}
              key={row.id}
              onClick={() => {
                onChange(row.id);
                setOpen(false);
              }}
            >
              {ingredientDisplayName(row.inci_name)}
              <small>
                {ingredientAliases(aliasGroups.get(row.id) ?? [], row.id, query)
                  .map((a) => ingredientDisplayName(a.alias))
                  .join(" · ")}
              </small>
              <small> · {row.verified_at ? "verified" : "unverified"}</small>
            </button>
          ))}
          {!rows.length && <p>No matching ingredients or aliases.</p>}
        </div>
      )}
    </div>
  );
}
