import { persistSubmissionDraft } from "@/lib/server/submission-draft";
import { isUuid, parseDraftBatch } from "@/lib/shared/submission-draft/payload";
import { NextResponse } from "next/server";

export async function POST(
  request: Request,
  context: { params: Promise<{ id: string }> },
) {
  const { id } = await context.params;
  if (!isUuid(id))
    return NextResponse.json({ error: "Invalid submission" }, { status: 400 });
  if (request.headers.get("origin") !== new URL(request.url).origin)
    return NextResponse.json({ error: "Invalid origin" }, { status: 403 });
  let payload: unknown;
  try {
    const body = await request.text();
    if (new TextEncoder().encode(body).length > 60000)
      throw new Error("Draft exceeds save limit");
    payload = parseDraftBatch(JSON.parse(body));
  } catch {
    return NextResponse.json(
      { error: "Invalid draft request" },
      { status: 400 },
    );
  }
  const result = await persistSubmissionDraft(id, payload);
  return NextResponse.json(result, { status: result.error ? 400 : 200 });
}
