"use client";
import { autoVerifyCosing } from "@/app/actions";
import { useMutation } from "@/components/mutations";
import type { SectionData } from "@/lib/shared/section-data";
import {
  ingredientCosingRef,
  ingredientDisplayName,
} from "@/lib/shared/workspace";
import Link from "next/link";

function productCount(data: SectionData<"to-verify">, ingredientId: string) {
  const formulas = new Set(
    data.product_ingredients
      .filter((pi) => pi.ingredient_id === ingredientId)
      .map((pi) => pi.formula_id),
  );
  return new Set(
    data.product_formulas
      .filter((f) => formulas.has(f.id))
      .map((f) => f.product_id),
  ).size;
}
export function VerifyList({ data }: { data: SectionData<"to-verify"> }) {
  const batch = useMutation();
  const rows = data.ingredients
    .filter((i) => !i.verified_at && !i.merged_into_id)
    .sort((a, b) => a.created_at.localeCompare(b.created_at));
  return (
    <>
      <span className="eyebrow">EVIDENCE BEFORE ENRICHMENT</span>
      <h1>
        To Verify <span className="chip">{rows.length}</span>
      </h1>
      <p className="lede">
        Confirm that each ingredient exists before writing its story.
      </p>
      <button
        disabled={batch.pending || !rows.length}
        onClick={() => batch.run(() => autoVerifyCosing())}
      >
        Auto-verify with CosIng
      </button>
      {batch.feedback}
      {rows.length ? (
        <table>
          <thead>
            <tr>
              <th>Ingredient</th>
              <th>CosIng</th>
              <th>Products</th>
              <th>Submission</th>
              <th>Created</th>
              <th>Action</th>
            </tr>
          </thead>
          <tbody>
            {rows.map((i) => {
              const cosingRef = ingredientCosingRef(i, data);
              return (
                <tr key={i.id}>
                  <td>
                    <Link href={"/to-verify?id=" + i.id}>
                      {ingredientDisplayName(i.inci_name)}
                    </Link>
                  </td>
                  <td>
                    {cosingRef ? "Ref " + cosingRef : "No CosIng reference"}
                  </td>
                  <td>{productCount(data, i.id)}</td>
                  <td>
                    {data.submissions
                      .filter((submission) => submission.id === i.origin_submission_id)
                      .map((submission) => (
                        <Link key={submission.id} href={`/submissions?id=${submission.id}`}>
                          {submission.brand_name} · {submission.product_name}
                        </Link>
                      ))}
                  </td>
                  <td>{new Date(i.created_at).toLocaleString()}</td>
                  <td>
                    <Link href={"/to-verify?id=" + i.id}>Verify →</Link>
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      ) : (
        <p className="empty">Every active ingredient has been verified.</p>
      )}
    </>
  );
}
