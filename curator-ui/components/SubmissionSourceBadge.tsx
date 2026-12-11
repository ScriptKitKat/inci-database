import type { SubmissionSource } from "@/lib/types";

export function SubmissionSourceBadge({ source }: { source: SubmissionSource }) {
  return source === "scan" ? <span className="badge">From scan</span> : null;
}
