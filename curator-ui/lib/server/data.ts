import "server-only";
import { requireCurator } from "./session";
import type { Snapshot } from "@/lib/shared/types";

const tables: (keyof Snapshot)[] = [
  "brands",
  "products",
  "ingredients",
  "ingredient_aliases",
  "ingredient_profiles",
  "product_formulas",
  "product_ingredients",
  "submissions",
  "submission_jobs",
  "submission_tokens",
  "audit_log",
  "ingredient_drafts",
  "tags",
  "functions",
  "sources",
  "ingredient_notes",
  "ingredient_warnings",
  "ingredient_regulations",
  "ingredient_interactions",
  "ingredient_sources",
  "ingredient_functions",
  "ingredient_tags",
  "submission_photos",
  "product_images",
];
export async function loadWorkspace(): Promise<Snapshot> {
  const { client } = await requireCurator();
  const entries = await Promise.all(
    tables.map(async (table) => {
      const rows: unknown[] = [];
      for (let offset = 0; ; offset += 1000) {
        const order =
          table === "product_ingredients"
            ? ["formula_id", "position"]
            : table === "submission_tokens"
              ? ["submission_id", "position"]
              : table === "submission_photos"
                ? ["submission_id", "sort_order"]
                : table === "submission_jobs"
                  ? ["submission_id"]
                  : table === "ingredient_profiles"
                    ? ["ingredient_id"]
                    : table === "ingredient_sources"
                      ? ["ingredient_id", "source_id", "supports"]
                      : table === "ingredient_tags"
                        ? ["ingredient_id", "tag_id"]
                        : table === "ingredient_functions"
                          ? ["ingredient_id", "function_id"]
                          : ["id"];
        let query = client.from(table).select("*");
        for (const column of order) query = query.order(column);
        const { data, error } = await query.range(offset, offset + 999);
        if (error) throw new Error(`${table}: ${error.message}`);
        rows.push(...data);
        if (data.length < 1000) break;
      }
      return [table, rows];
    }),
  );
  const snapshot = Object.fromEntries(entries) as Snapshot;
  snapshot.audit_log.sort((a, b) => b.created_at.localeCompare(a.created_at));
  snapshot.submission_photos = await Promise.all(
    snapshot.submission_photos.map(async (photo) => {
      const { data, error } = await client.storage
        .from("product-submission-photos")
        .createSignedUrl(photo.storage_path, 3600);
      if (error) throw new Error("Submission photo could not be signed");
      return { ...photo, url: data.signedUrl };
    }),
  );
  snapshot.product_images = snapshot.product_images.map((photo) => ({
    ...photo,
    url: client.storage.from("product-images").getPublicUrl(photo.storage_path)
      .data.publicUrl,
  }));
  return snapshot;
}
