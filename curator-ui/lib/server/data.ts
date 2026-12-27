import {
  sectionTables,
  type Section,
  type SectionData,
} from "@/lib/shared/section-data";
import type { Snapshot } from "@/lib/shared/types";
import "server-only";
import { requireCurator } from "./session";

const columns = {
  brands: ["id", "name", "website"],
  products: ["id", "brand_id", "name", "barcode"],
  ingredients: [
    "id",
    "inci_name",
    "cosing_ref_no",
    "cas_no",
    "ec_no",
    "verified_at",
    "verified_by",
    "merged_into_id",
    "created_at",
  ],
  ingredient_aliases: ["id", "ingredient_id", "alias"],
  ingredient_profiles: ["ingredient_id", "rating", "summary", "source_id"],
  product_formulas: [
    "id",
    "product_id",
    "version",
    "is_current",
    "submission_id",
  ],
  product_ingredients: [
    "formula_id",
    "position",
    "raw_text",
    "ingredient_id",
    "is_optional",
  ],
  submissions: [
    "curator_draft",
    "id",
    "brand_name",
    "product_name",
    "status",
    "created_at",
    "product_id",
    "reject_reason",
  ],
  submission_jobs: ["submission_id", "attempts", "last_error", "locked_at"],
  submission_tokens: [
    "id",
    "submission_id",
    "position",
    "raw_text",
    "ingredient_id",
    "suggested_ingredient_id",
    "resolution",
    "evidence",
  ],
  audit_log: [
    "id",
    "entity_type",
    "entity_id",
    "action",
    "before",
    "after",
    "actor",
    "reason",
    "created_at",
    "payload",
  ],
  ingredient_drafts: [
    "id",
    "ingredient_id",
    "proposal",
    "status",
    "created_at",
  ],
  tags: ["id", "type", "label"],
  functions: ["id", "code", "label", "description"],
  sources: ["id", "url", "title"],
  ingredient_notes: [
    "id",
    "ingredient_id",
    "kind",
    "body",
    "sort_order",
    "source_id",
  ],
  ingredient_warnings: [
    "id",
    "ingredient_id",
    "kind",
    "scope",
    "severity",
    "message",
    "source_id",
  ],
  ingredient_regulations: [
    "id",
    "ingredient_id",
    "authority",
    "status",
    "annex_ref",
    "max_concentration",
    "conditions",
    "checked_at",
    "source_id",
  ],
  ingredient_interactions: [
    "id",
    "ingredient_a_id",
    "ingredient_b_id",
    "kind",
    "message",
    "source_id",
  ],
  ingredient_sources: ["ingredient_id", "source_id", "supports"],
  ingredient_functions: ["ingredient_id", "function_id", "source_id"],
  ingredient_tags: ["ingredient_id", "tag_id", "source_id"],
  submission_photos: ["submission_id", "storage_path", "sort_order"],
  product_images: ["id", "product_id", "storage_path", "sort_order"],
} as const satisfies {
  [K in keyof Snapshot]: readonly (keyof Snapshot[K][number])[];
};

const orders: Partial<Record<keyof Snapshot, readonly string[]>> = {
  product_ingredients: ["formula_id", "position"],
  submission_tokens: ["submission_id", "position"],
  submission_photos: ["submission_id", "sort_order"],
  submission_jobs: ["submission_id"],
  ingredient_profiles: ["ingredient_id"],
  ingredient_sources: ["ingredient_id", "source_id", "supports"],
  ingredient_tags: ["ingredient_id", "tag_id"],
  ingredient_functions: ["ingredient_id", "function_id"],
};

async function loadTables<K extends keyof Snapshot>(
  client: Awaited<ReturnType<typeof requireCurator>>["client"],
  tables: readonly K[],
  section?: Section,
): Promise<Pick<Snapshot, K>> {
  const entries = await Promise.all(
    tables.map(async (table) => {
      const rows: unknown[] = [];
      for (let offset = 0; ; offset += 1000) {
        let query = client.from(table).select(columns[table].join(","));
        if (table === "audit_log" && section === "to-verify")
          query = query.eq("entity_type", "cosing_lookup");
        if (
          table === "ingredient_drafts" &&
          (section === "ingredients" || section === "ai-drafts")
        )
          query = query.eq("status", "pending");
        for (const column of orders[table] ?? ["id"])
          query = query.order(column);
        const { data, error } = await query.range(offset, offset + 999);
        if (error) throw new Error(`${table}: ${error.message}`);
        rows.push(...data);
        if (data.length < 1000) break;
      }
      if (table === "audit_log")
        (rows as Snapshot["audit_log"]).sort((a, b) =>
          b.created_at.localeCompare(a.created_at),
        );
      return [table, rows];
    }),
  );
  return Object.fromEntries(entries) as Pick<Snapshot, K>;
}

export async function loadSection<S extends Section>(
  section: S,
): Promise<SectionData<S>> {
  const { client } = await requireCurator();
  return loadTables<(typeof sectionTables)[S][number]>(
    client,
    sectionTables[section],
    section,
  );
}

export async function loadWorkspace(): Promise<Snapshot> {
  const { client } = await requireCurator();
  const snapshot = await loadTables(
    client,
    Object.keys(columns) as (keyof Snapshot)[],
  );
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
