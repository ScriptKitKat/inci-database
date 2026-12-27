"use client";
import { callRpc, retryAndRunWorker, runWorker } from "@/app/actions";
import { RpcButton, RpcForm, useMutation } from "@/components/mutations";
import type { SectionData } from "@/lib/shared/section-data";
import type { Job, Submission } from "@/lib/shared/types";
import {
  failedSubmissions,
  historyStatuses,
  processingSubmissions,
  submissionRows,
  type HistoryStatus,
} from "@/lib/shared/workspace";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";

type Mutation = ReturnType<typeof useMutation>;
function FailedJob({
  submission,
  job,
  mutation,
}: {
  submission: Submission;
  job: Job;
  mutation: Mutation;
}) {
  const [rejecting, setRejecting] = useState(false);
  return (
    <li>
      <div className="row">
        <Link href={`/submissions?id=${submission.id}`}>
          {submission.brand_name} · {submission.product_name}
        </Link>
        <small>
          {job.attempts} attempt{job.attempts === 1 ? "" : "s"}
        </small>
      </div>
      <p className="error">{job.last_error ?? "Maximum attempts reached"}</p>
      <div className="row">
        <button
          disabled={mutation.pending}
          onClick={() =>
            mutation.run(() =>
              callRpc("retry_submission_job", { p_id: submission.id }),
            )
          }
        >
          Retry
        </button>
        <button
          className="primary"
          disabled={mutation.pending}
          onClick={() => mutation.run(() => retryAndRunWorker(submission.id))}
        >
          Retry & Run Now
        </button>
        <button
          aria-expanded={rejecting}
          onClick={() => setRejecting(!rejecting)}
        >
          Reject
        </button>
      </div>
      {rejecting && (
        <RpcForm
          name="decide_submission"
          params={{ p_id: submission.id, p_status: "rejected" }}
          fields={[
            { name: "p_reason", label: "Rejection reason", required: true },
          ]}
          label="Reject submission"
        />
      )}
    </li>
  );
}
function FailedJobs({
  data,
  mutation,
}: {
  data: SectionData<"submissions">;
  mutation: Mutation;
}) {
  const failed = failedSubmissions(data);
  if (!failed.length) return null;
  return (
    <details className="alert">
      <summary>
        {failed.length} failed job{failed.length === 1 ? "" : "s"} need
        {failed.length === 1 ? "s" : ""} attention
      </summary>
      <ul>
        {failed.map(({ submission, job }) => (
          <FailedJob
            key={submission.id}
            submission={submission}
            job={job}
            mutation={mutation}
          />
        ))}
      </ul>
    </details>
  );
}

function ProcessingJobs({ data }: { data: SectionData<"submissions"> }) {
  const router = useRouter();
  const processing = processingSubmissions(data);
  if (!processing.length) return null;
  return (
    <details className="alert" open>
      <summary>
        {processing.length} job{processing.length === 1 ? "" : "s"} queued or
        running
      </summary>
      <ul>
        {processing.map(({ submission, job, status }) => (
          <li key={submission.id}>
            <div className="row">
              <Link href={"/submissions?id=" + submission.id}>
                {submission.brand_name} · {submission.product_name}
              </Link>
              <span className="chip">{status}</span>
              <small>
                {job.attempts} attempt{job.attempts === 1 ? "" : "s"}
              </small>
            </div>
          </li>
        ))}
      </ul>
      <button onClick={() => router.refresh()}>Refresh</button>
    </details>
  );
}
function SubmissionTable({ rows }: { rows: Submission[] }) {
  if (!rows.length) return <p className="empty">You’re all caught up here.</p>;
  return (
    <table>
      <thead>
        <tr>
          <th>Product</th>
          <th>Submitted brand</th>
          <th>Received</th>
          <th>Status</th>
          <th>Action</th>
        </tr>
      </thead>
      <tbody>
        {rows.map((s) => (
          <tr key={s.id}>
            <td>
              <Link href={`/submissions?id=${s.id}`}>{s.product_name}</Link>
            </td>
            <td>{s.brand_name}</td>
            <td>{new Date(s.created_at).toLocaleString()}</td>
            <td>
              <span className="chip">{s.check_status === "flagged" ? "Flagged" : s.status}</span>
            </td>
            <td>
              <Link href={`/submissions?id=${s.id}`}>Review →</Link>
            </td>
          </tr>
        ))}
      </tbody>
    </table>
  );
}
export function SubmissionsList({
  data,
}: {
  data: SectionData<"submissions">;
}) {
  const [view, setView] = useState<"review" | "history">("review");
  const [historyStatus, setHistoryStatus] = useState<HistoryStatus>("approved");
  const worker = useMutation();
  const [flaggedOnly, setFlaggedOnly] = useState(false);
  const ready = submissionRows(data, "ready").sort((a, b) =>
    Number(b.check_status === "flagged") - Number(a.check_status === "flagged"),
  );
  return (
    <>
      <header className="toolbar">
        <div>
          <span className="eyebrow">COMMUNITY SUBMISSIONS</span>
          <h1>A thoughtful second look.</h1>
          <p className="lede">
            Review labels, resolve ingredients, and welcome products into
            Glowly.
          </p>
        </div>
        <div className="stack">
          <RpcButton name="rematch_open_submissions" params={{}}>
            Re-match all open
          </RpcButton>
          <button
            disabled={worker.pending}
            onClick={() => worker.run(runWorker)}
          >
            {worker.pending ? "Dispatching…" : "Run worker now"}
          </button>
          {worker.feedback}
        </div>
      </header>
      <div className="tabs">
        <button
          className={view === "review" ? "active" : ""}
          onClick={() => setView("review")}
        >
          To Review <span className="chip">{ready.length}</span>
        </button>
        <button
          className={view === "history" ? "active" : ""}
          onClick={() => setView("history")}
        >
          History
        </button>
      </div>
      {view === "review" ? (
        <>
          <FailedJobs data={data} mutation={worker} />
          <ProcessingJobs data={data} />
          <label className="check">
            <input type="checkbox" checked={flaggedOnly} onChange={(event) => setFlaggedOnly(event.target.checked)} />
            Flagged
          </label>
          <SubmissionTable rows={flaggedOnly ? ready.filter((row) => row.check_status === "flagged") : ready} />
        </>
      ) : (
        <>
          <div className="row" role="group" aria-label="History status">
            {historyStatuses.map((status) => (
              <button
                key={status}
                aria-pressed={status === historyStatus}
                className={status === historyStatus ? "primary" : ""}
                onClick={() => setHistoryStatus(status)}
              >
                {status[0].toUpperCase() + status.slice(1)}{" "}
                <span className="chip">
                  {submissionRows(data, status).length}
                </span>
              </button>
            ))}
          </div>
          <SubmissionTable rows={submissionRows(data, historyStatus)} />
        </>
      )}
    </>
  );
}
