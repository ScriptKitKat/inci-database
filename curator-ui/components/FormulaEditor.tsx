"use client";
import type { FormulaItem, Snapshot } from "@/lib/shared/types";
import { IngredientPicker } from "./IngredientPicker";
export function FormulaEditor({
  data,
  items,
  onChange,
  readOnly = false,
}: {
  data: Pick<Snapshot, "ingredients" | "ingredient_aliases">;
  items: FormulaItem[];
  onChange: (items: FormulaItem[]) => void;
  readOnly?: boolean;
}) {
  function edit(index: number, patch: Partial<FormulaItem>) {
    onChange(
      items.map((item, i) => (i === index ? { ...item, ...patch } : item)),
    );
  }
  function move(index: number, direction: number) {
    const next = [...items];
    [next[index], next[index + direction]] = [
      next[index + direction],
      next[index],
    ];
    onChange(next.map((item, position) => ({ ...item, position })));
  }
  return (
    <div>
      {items.map((item, index) => (
        <div className="formula-row" key={index}>
          <span>{index + 1}</span>
          <input
            aria-label={`Ingredient text ${index + 1}`}
            value={item.raw_text}
            disabled={readOnly}
            onChange={(e) => edit(index, { raw_text: e.target.value })}
          />
          <IngredientPicker
            data={data}
            value={item.ingredient_id}
            disabled={readOnly}
            onChange={(id) => edit(index, { ingredient_id: id })}
          />
          <div className="row">
            <label className="check">
              <input
                type="checkbox"
                checked={item.is_optional}
                disabled={readOnly}
                onChange={(e) => edit(index, { is_optional: e.target.checked })}
              />
              Optional
            </label>
            {!readOnly && (
              <>
                <button
                  type="button"
                  aria-label={`Move ingredient ${index + 1} up`}
                  disabled={index === 0}
                  onClick={() => move(index, -1)}
                >
                  ↑
                </button>
                <button
                  type="button"
                  aria-label={`Move ingredient ${index + 1} down`}
                  disabled={index === items.length - 1}
                  onClick={() => move(index, 1)}
                >
                  ↓
                </button>
                <button
                  type="button"
                  onClick={() => onChange(items.filter((_, i) => i !== index))}
                >
                  Remove
                </button>
              </>
            )}
          </div>
        </div>
      ))}
      {!readOnly && (
        <button
          type="button"
          onClick={() =>
            onChange([
              ...items,
              {
                position: items.length,
                raw_text: "",
                ingredient_id: null,
                is_optional: false,
              },
            ])
          }
        >
          + Add ingredient
        </button>
      )}
    </div>
  );
}
