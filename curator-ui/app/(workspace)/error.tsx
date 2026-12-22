"use client";
export default function WorkspaceError({ reset }: { reset: () => void }) {
  return (
    <section className="panel">
      <h1>Workspace unavailable</h1>
      <p role="alert">
        The workspace could not be loaded. Check the local Supabase connection
        and try again.
      </p>
      <button onClick={reset}>Try again</button>
    </section>
  );
}
