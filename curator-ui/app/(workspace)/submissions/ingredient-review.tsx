"use client";

import { IngredientDrawer } from "@/components/IngredientDrawer";
import type { IngredientDetailData } from "@/lib/shared/detail-data";
import { useRouter } from "next/navigation";

export function SubmissionIngredientReview({
  data,
  id,
  submissionId,
}: {
  data: IngredientDetailData;
  id: string;
  submissionId: string;
}) {
  const router = useRouter();
  return (
    <IngredientDrawer
      data={data}
      id={id}
      onClose={() =>
        router.replace(`/submissions?id=${submissionId}`, { scroll: false })
      }
    />
  );
}
