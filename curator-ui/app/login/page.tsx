import { signIn } from "@/app/actions";
export default async function Login({
  searchParams,
}: {
  searchParams: Promise<Record<string, string>>;
}) {
  const params = await searchParams;
  return (
    <main className="login">
      <form action={signIn} className="panel stack">
        <span className="eyebrow">GLOWLY / CURATOR</span>
        <h1>
          A little care,
          <br />
          behind every ingredient.
        </h1>
        <p>Sign in to the curator workspace.</p>
        {params.error && (
          <p role="alert">Email or password was not accepted.</p>
        )}
        {params.unauthorized && (
          <p role="alert">
            Not authorized. Your account requires curator access.
          </p>
        )}
        <label>
          Email
          <input name="email" type="email" required autoComplete="username" />
        </label>
        <label>
          Password
          <input
            name="password"
            type="password"
            required
            autoComplete="current-password"
          />
        </label>
        <button className="primary">Sign in</button>
      </form>
    </main>
  );
}
