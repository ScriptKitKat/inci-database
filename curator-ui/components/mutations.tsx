"use client";
import { useState, useTransition, type ReactNode } from "react";
import { callRpc } from "@/app/actions";
import type { Result, RpcName } from "@/lib/shared/types";
import { optionLabel, optionValue, type Option } from "@/lib/shared/catalog";

export function useMutation() {
  const [pending, start] = useTransition();
  const [message, setMessage] = useState("");
  const [failed, setFailed] = useState(false);
  function run(task: () => Promise<Result>, done?: (data: unknown) => void) {
    start(async () => {
      setMessage("");
      try {
        const result = await task();
        setFailed(!!result.error);
        setMessage(result.error ?? result.message ?? "Saved");
        if (!result.error) {
          done?.(result.data);
        }
      } catch (error) {
        setFailed(true);
        setMessage(error instanceof Error ? error.message : "Action failed");
      }
    });
  }
  return {
    run,
    pending,
    feedback: message ? (
      <span
        role={failed ? "alert" : "status"}
        className={`feedback ${failed ? "error" : "success"}`}
      >
        {message}
      </span>
    ) : null,
  };
}
export type Field = {
  name: string;
  label: string;
  value?: string | number | null;
  options?: Option[];
  type?: "text" | "url" | "date" | "number" | "textarea";
  required?: boolean;
};
export function RpcForm({
  name,
  params = {},
  fields = [],
  label = "Save",
  children,
  onSaved,
}: {
  name: RpcName;
  params?: Record<string, unknown>;
  fields?: Field[];
  label?: string;
  children?: ReactNode;
  onSaved?: () => void;
}) {
  const mutation = useMutation();
  const [values, setValues] = useState<Record<string, string>>(() =>
    Object.fromEntries(
      fields.map((field) => [
        field.name,
        String(
          field.value ?? (field.options ? optionValue(field.options[0]) : ""),
        ),
      ]),
    ),
  );
  const change = (name: string, value: string) =>
    setValues((current) => ({ ...current, [name]: value }));
  return (
    <form
      className="stack"
      onSubmit={(event) => {
        event.preventDefault();
        const form = new FormData(event.currentTarget);
        const values = Object.fromEntries(
          fields.map((f) => [
            f.name,
            form.get(f.name) === ""
              ? null
              : f.type === "number"
                ? Number(form.get(f.name))
                : form.get(f.name),
          ]),
        );
        mutation.run(() => callRpc(name, { ...params, ...values }), onSaved);
      }}
    >
      {fields.map((field) => (
        <label key={field.name}>
          {field.label}
          {field.options ? (
            <select
              aria-label={field.label}
              name={field.name}
              value={values[field.name] ?? ""}
              onChange={(event) => change(field.name, event.target.value)}
            >
              {field.options.map((o) => (
                <option key={optionValue(o)} value={optionValue(o)}>
                  {optionLabel(o)}
                </option>
              ))}
            </select>
          ) : field.type === "textarea" ? (
            <textarea
              aria-label={field.label}
              name={field.name}
              value={values[field.name] ?? ""}
              onChange={(event) => change(field.name, event.target.value)}
              required={field.required}
            />
          ) : (
            <input
              aria-label={field.label}
              name={field.name}
              type={field.type ?? "text"}
              value={values[field.name] ?? ""}
              onChange={(event) => change(field.name, event.target.value)}
              required={field.required}
            />
          )}
        </label>
      ))}
      {children}
      <div>
        <button disabled={mutation.pending} className="primary">
          {mutation.pending ? "Saving…" : label}
        </button>
      </div>
      {mutation.feedback}
    </form>
  );
}
export function RpcButton({
  name,
  params,
  children,
}: {
  name: RpcName;
  params: Record<string, unknown>;
  children: ReactNode;
}) {
  const mutation = useMutation();
  return (
    <span>
      <button
        disabled={mutation.pending}
        onClick={() => mutation.run(() => callRpc(name, params))}
      >
        {children}
      </button>
      {mutation.feedback}
    </span>
  );
}
