import {
  type AppleConfig,
  type Fetch,
  readAppleConfig,
  type ReadEnvironment,
  revokeAppleToken,
} from "./apple.ts";

function json(body: Record<string, unknown>, status: number): Response {
  return Response.json(body, {
    status,
    headers: { "Cache-Control": "no-store" },
  });
}

export function createHandler(read: ReadEnvironment, fetcher: Fetch) {
  return async (request: Request): Promise<Response> => {
    if (request.method !== "POST") {
      const response = json({ error: "Method not allowed" }, 405);
      response.headers.set("Allow", "POST");
      return response;
    }

    const authorization = request.headers.get("Authorization");
    if (!authorization || !/^Bearer \S+$/i.test(authorization)) {
      return json({ error: "Unauthorized" }, 401);
    }

    try {
      const url = read("SUPABASE_URL")?.trim();
      const anonKey = read("SUPABASE_ANON_KEY")?.trim();
      if (!url || !anonKey) {
        return json({ error: "Service unavailable" }, 500);
      }
      const auth = await fetcher(new URL("/auth/v1/user", url), {
        headers: { Authorization: authorization, apikey: anonKey },
        redirect: "error",
        signal: AbortSignal.timeout(10_000),
      });
      if (auth.status === 401 || auth.status === 403) {
        return json({ error: "Unauthorized" }, 401);
      }
      if (!auth.ok) return json({ error: "Service unavailable" }, 502);
      const user: unknown = await auth.json();
      if (
        !user || typeof user !== "object" || !("id" in user) ||
        typeof user.id !== "string" || !user.id.trim()
      ) {
        return json({ error: "Unauthorized" }, 401);
      }

      let body: unknown;
      try {
        body = await request.json();
      } catch {
        return json({ error: "Invalid request" }, 400);
      }
      if (
        !body || typeof body !== "object" || !("authorization_code" in body) ||
        typeof body.authorization_code !== "string" ||
        !body.authorization_code.trim()
      ) {
        return json({ error: "Invalid request" }, 400);
      }

      let config: AppleConfig;
      try {
        config = readAppleConfig(read);
      } catch {
        return json({ error: "Service unavailable" }, 500);
      }
      await revokeAppleToken(config, body.authorization_code, fetcher);
      return json({ revoked: true }, 200);
    } catch {
      return json({ error: "Service unavailable" }, 502);
    }
  };
}
