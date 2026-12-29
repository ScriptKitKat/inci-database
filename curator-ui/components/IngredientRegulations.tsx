import type { IngredientDetailData } from "@/lib/shared/detail-data";

export function IngredientRegulations({
  ingredientId,
  data,
}: {
  ingredientId: string;
  data: Pick<
    IngredientDetailData,
    "ingredient_regulatory_flags" | "ingredient_eu_annex_entries"
  >;
}) {
  const flags = data.ingredient_regulatory_flags.filter(
    (row) => row.ingredient_id === ingredientId,
  );
  const entries = data.ingredient_eu_annex_entries.filter(
    (row) => row.ingredient_id === ingredientId,
  );
  return (
    <section className="panel" aria-label="Regulations & allergens">
      <h3>Regulations &amp; allergens</h3>
      {!flags.length && !entries.length && (
        <small>No regulatory or allergen entries recorded.</small>
      )}
      {flags.map((flag) => (
        <div key={`${flag.source}-${flag.reference_key}`}>
          {flag.source === "eu_fragrance_allergen" && (
            <>
              <span className="chip">
                EU fragrance allergen · Annex III/{flag.reference_key}
              </span>
              <p>
                {flag.label} · Label above {flag.details.leave_on_threshold_percent}%
                {" "}leave-on / {flag.details.rinse_off_threshold_percent}% rinse-off.
              </p>
            </>
          )}
          {flag.source === "echa_skin_sensitizer" && (
            <>
              <span className="chip">
                ECHA skin sensitizer · {flag.details.classification} · {flag.details.hazard_statement}
              </span>
              <p>{flag.label} · Index {flag.reference_key}</p>
            </>
          )}
          {flag.source === "fda_cosmetic" && (
            <>
              <span className="chip">
                FDA {flag.details.status} · {flag.reference_key}
              </span>
              <p>{flag.details.summary}</p>
            </>
          )}
        </div>
      ))}
      {entries.map((entry) => (
        <div key={`${entry.annex}-${entry.reference_no}`}>
          <span className="chip">
            EU Annex {entry.annex}/{entry.reference_no} · {entry.status}
          </span>
          {entry.max_concentration && (
            <p>Maximum concentration: {entry.max_concentration}</p>
          )}
          {entry.product_types && <p>{entry.product_types}</p>}
          {entry.conditions && (
            <p style={{ whiteSpace: "pre-line" }}>{entry.conditions}</p>
          )}
        </div>
      ))}
    </section>
  );
}
