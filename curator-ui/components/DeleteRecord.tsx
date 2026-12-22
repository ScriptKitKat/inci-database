"use client";
import { useRouter } from "next/navigation";
import { callRpc } from "@/app/actions";
import type { RpcName } from "@/lib/shared/types";
import { useMutation } from "./mutations";

export function DeleteRecord({
  name,
  id,
  label,
  listHref,
  note,
}: {
  name: RpcName;
  id: string;
  label: string;
  listHref: string;
  note: string;
}) {
  const router = useRouter();
  const mutation = useMutation();
  return (
    <details className="panel">
      <summary className="danger">Delete {label}</summary>
      <p>{note}</p>
      <form
        className="stack"
        onSubmit={(event) => {
          event.preventDefault();
          const reason = String(new FormData(event.currentTarget).get("reason") ?? "");
          mutation.run(
            () => callRpc(name, { p_id: id, p_reason: reason }),
            () => router.push(listHref),
          );
        }}
      >
        <label>
          Reason
          <textarea aria-label="Delete reason" name="reason" required />
        </label>
        <button className="danger" disabled={mutation.pending}>
          Permanently delete {label}
        </button>
        {mutation.feedback}
      </form>
    </details>
  );
}
