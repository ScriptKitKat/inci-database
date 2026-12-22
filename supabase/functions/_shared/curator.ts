import { createClient, type SupabaseClient } from "@supabase/supabase-js";

export class RequestError extends Error {
  constructor(public status: number, message: string) {
    super(message);
  }
}

export type Curator = { client: SupabaseClient; userId: string };
export type Authenticate = (authorization: string) => Promise<Curator>;
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

export function secret(name: string): string {
  const value = Deno.env.get(name);
  if (!value) throw new RequestError(503, `${name} is not configured`);
  return value;
}

export const authenticateCurator: Authenticate = async (authorization) => {
  const client = createClient(
    secret("SUPABASE_URL"),
    secret("SUPABASE_ANON_KEY"),
    {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false },
    },
  );
  const { data, error } = await client.auth.getUser(authorization.slice(7));
  if (error || !data.user) throw new RequestError(401, "Sign in required");
  if (data.user.app_metadata.glowly_curator !== true) {
    throw new RequestError(403, "Curator access required");
  }
  return { client, userId: data.user.id };
};

export function curatorHandler(
  action: (body: Record<string, unknown>, curator: Curator) => Promise<unknown>,
  authenticate: Authenticate = authenticateCurator,
) {
  return async (request: Request): Promise<Response> => {
    const json = (body: unknown, status: number) =>
      Response.json(body, { status, headers: cors });
    if (request.method === "OPTIONS") {
      return new Response(null, { headers: cors });
    }
    if (request.method !== "POST") return json({ error: "POST required" }, 405);
    try {
      const authorization = request.headers.get("Authorization") ?? "";
      if (!/^Bearer \S+$/i.test(authorization)) {
        throw new RequestError(401, "Sign in required");
      }
      const curator = await authenticate(authorization);
      let body;
      try {
        body = await request.json();
      } catch {
        throw new RequestError(400, "JSON object required");
      }
      if (!body || typeof body !== "object" || Array.isArray(body)) {
        throw new RequestError(400, "JSON object required");
      }
      return json(await action(body, curator), 200);
    } catch (error) {
      if (error instanceof RequestError) {
        return json({ error: error.message }, error.status);
      }
      return json({ error: "Request failed" }, 502);
    }
  };
}

export function ingredientIds(value: unknown, maximum: number): string[] {
  if (
    !Array.isArray(value) || value.length < 1 || value.length > maximum ||
    value.some(
      (id) =>
        typeof id !== "string" ||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(
          id,
        ),
    )
  ) throw new RequestError(400, `Choose 1–${maximum} ingredient UUIDs`);
  return [...new Set(value)];
}

export type BatchInput =
  | { mode: "pipeline" }
  | { mode: "drafts"; ids?: string[]; limit?: number; sections?: DraftSection[] };

export function batchInput(body: Record<string, unknown>): BatchInput {
  const mode = body.mode ?? "drafts";
  if (mode !== "drafts" && mode !== "pipeline") {
    throw new RequestError(400, "mode must be pipeline or drafts");
  }
  if (mode === "pipeline") {
    if (
      body.ingredient_ids !== undefined || body.draft_limit !== undefined ||
      body.sections !== undefined
    ) {
      throw new RequestError(400, "Draft options require drafts mode");
    }
    return { mode };
  }
  const ids = body.ingredient_ids === undefined
    ? undefined
    : ingredientIds(body.ingredient_ids, Number.MAX_SAFE_INTEGER);
  const limit = body.draft_limit;
  if (
    limit !== undefined &&
    (typeof limit !== "number" || !Number.isInteger(limit) || limit < 1 ||
      limit > 100)
  ) {
    throw new RequestError(400, "draft_limit must be an integer from 1 to 100");
  }
  return { mode, ids, limit, sections: draftSections(body.sections) };
}

export const draftSectionKeys = [
  "summary",
  "quick_facts",
  "notes",
  "functions",
  "tags",
  "warnings",
  "regulations",
  "pairings",
] as const;
export type DraftSection = typeof draftSectionKeys[number];

export function draftSections(value: unknown): DraftSection[] | undefined {
  if (value === undefined || value === null) return undefined;
  if (!Array.isArray(value) || value.length === 0) {
    throw new RequestError(400, "sections must be a non-empty array");
  }
  const sections: DraftSection[] = [];
  for (const item of value) {
    if (
      typeof item !== "string" ||
      !(draftSectionKeys as readonly string[]).includes(item)
    ) {
      throw new RequestError(400, "unknown draft section");
    }
    if (!sections.includes(item as DraftSection)) {
      sections.push(item as DraftSection);
    }
  }
  return sections;
}
