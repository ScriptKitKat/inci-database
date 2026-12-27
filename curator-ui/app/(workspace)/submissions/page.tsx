import {
  loadSection,
  loadSubmissionDetail,
  loadVerifyDetail,
} from "@/lib/server/data";
import { SubmissionIngredientReview } from "./ingredient-review";
import { SubmissionsList } from "./list";
import { SubmissionsWorkspace } from "./workspace";

export default async function Page({
  searchParams,
}: {
  searchParams: Promise<{ id?: string; ingredient?: string }>;
}) {
  const { id, ingredient } = await searchParams;
  if (id) {
    const data = await loadSubmissionDetail(id);
    return (
      <SubmissionsWorkspace data={data} id={id}>
        {ingredient && (
          <SubmissionIngredientReview
            data={await loadVerifyDetail(ingredient)}
            id={ingredient}
            submissionId={id}
          />
        )}
      </SubmissionsWorkspace>
    );
  }
  return <SubmissionsList data={await loadSection("submissions")} />;
}
