export const ingredientRatings = [
  { value: "ew_ew", label: "Ew ew" },
  { value: "neutral", label: "Neutral" },
  { value: "goodie", label: "Goodie" },
  { value: "wowza", label: "Wowza" },
] as const;

export type IngredientRating = typeof ingredientRatings[number]["value"];

export function isIngredientRating(value: unknown): value is IngredientRating {
  return ingredientRatings.some((rating) => rating.value === value);
}
