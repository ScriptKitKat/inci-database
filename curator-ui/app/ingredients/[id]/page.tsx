import { getMergedIngredient } from "@/lib/cleanup-data";
import { IngredientMerge } from "@/components/IngredientMerge";
import { getIngredientWorkspace } from "@/lib/ingredient-workspace-data";
import { IngredientWorkspaceEditor } from "@/components/IngredientWorkspaceEditor";
import { IngredientTags } from "@/components/IngredientTags";
import { ProductHistory } from "@/components/ProductHistory";
import Link from "next/link";
import { getIngredientReviewDetail } from "@/lib/data";
import { triggerLabel } from "@/lib/review";
import { IngredientReviewForm } from "@/components/IngredientReviewForm";

function display(value: unknown): string {
  if (value === null || value === undefined || value === "") return "Not set";
  if (Array.isArray(value)) return value.length ? value.map(display).join("; ") : "Not set";
  return typeof value === "string" ? value : JSON.stringify(value);
}

function ReviewFields({ fields }: { fields: Record<string, unknown> }) {
  return <dl className="meta-grid">
    <div><dt>Rating</dt><dd>{display(fields.rating)}</dd></div>
    <div><dt>Functions</dt><dd>{display(fields.functions)}</dd></div>
    <div><dt>Quick facts</dt><dd>{display(fields.quick_facts)}</dd></div>
    <div><dt>Summary</dt><dd>{display(fields.summary)}</dd></div>
    <div><dt>Details</dt><dd>{display(fields.details)}</dd></div>
  </dl>;
}

export default async function IngredientPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const [detail, workspace, merged] = await Promise.all([getIngredientReviewDetail(id), getIngredientWorkspace(id), getMergedIngredient(id)]);
  return <main className="page-shell detail-page ingredient-review">
    <Link className="back" href="/">← Review queue</Link>
    <Link className="back" href="/ingredients">← Ingredients</Link>
    {detail.pendingReview && <p className="eyebrow">{triggerLabel(detail.reason)}</p>}
    <h1>{detail.ingredient.inci_name}</h1>
    {detail.pendingReview && <><section>
      <h2>Ingredient context</h2>
      {detail.information ? <dl className="meta-grid">
        <div><dt>CosIng</dt><dd>{Object.keys(detail.information.cosing_information || {}).length
          ? JSON.stringify(detail.information.cosing_information) : "No CosIng information available."}</dd></div>
      </dl> : <p>No ingredient information or CosIng context available.</p>}
    </section>
    <section><h2>Model proposal</h2>
      {detail.proposal ? <>
        <ReviewFields fields={detail.proposal} />
        <dl className="meta-grid">
          <div><dt>Confidence</dt><dd>{display(detail.proposal.confidence)}</dd></div>
          <div><dt>Rationale</dt><dd>{display(detail.proposal.rationale)}</dd></div>
        </dl>
      </> : <p>No model proposal was stored for this review.</p>}
    </section>
    </>}
    <section><h2>Current draft</h2>
      <ReviewFields fields={{ ...detail.information, ...detail.writeup }} />
      <p>Editorial status: {String(detail.writeup?.editorial_metadata.status || "Not set")}</p>
    </section>
    {detail.pendingReview && <IngredientReviewForm detail={detail} />}
    {merged && <p>Merged into <Link href={`/ingredients/${merged.id}`}>{merged.inci_name}</Link></p>}
    {!workspace.ingredient.retired && <IngredientMerge source={id} />}
    {!merged && <IngredientWorkspaceEditor key={JSON.stringify(workspace) + JSON.stringify(detail)} workspace={workspace} detail={detail} />}
    {!merged && <IngredientTags key={JSON.stringify(workspace.tags)} ingredientId={id} retired={workspace.ingredient.retired} tags={workspace.tags} catalog={workspace.tagCatalog} />}
    <ProductHistory history={workspace.history} entity="ingredient" />
  </main>;
}
