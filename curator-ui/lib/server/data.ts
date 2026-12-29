import {
  sectionTables,
  type Section,
  type SectionData,
} from "@/lib/shared/section-data";
import {
  ingredientChildTables,
  ingredientDetailTables,
  productDetailTables,
  submissionDetailTables,
  type BrandDetailData,
  type DraftDetailData,
  type IngredientDetailData,
  type ProductDetailData,
  type SubmissionDetailData,
} from "@/lib/shared/detail-data";
import { notFound } from "next/navigation";
import type { Snapshot } from "@/lib/shared/types";
import "server-only";
import { requireCurator } from "./session";

const columns = {
  brands: ["id", "name", "website"],
  products: ["id", "brand_id", "name", "barcode"],
  ingredients: [
    "origin_submission_id",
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
    "check_status",
    "check_flags",
    "checked_at",
    "flags_acknowledged_at",
    "flags_acknowledged_by",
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
  ingredient_eu_annex_entries: [
    "ingredient_id",
    "annex",
    "reference_no",
    "status",
    "max_concentration",
    "product_types",
    "conditions",
  ],
  ingredient_regulatory_flags: [
    "ingredient_id",
    "source",
    "reference_key",
    "label",
    "details",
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
  ingredient_eu_annex_entries: ["ingredient_id", "annex", "reference_no"],
  ingredient_regulatory_flags: ["ingredient_id", "source", "reference_key"],
  ingredient_profiles: ["ingredient_id"],
  ingredient_sources: ["ingredient_id", "source_id", "supports"],
  ingredient_tags: ["ingredient_id", "tag_id"],
  ingredient_functions: ["ingredient_id", "function_id"],
};

type Client = Awaited<ReturnType<typeof requireCurator>>["client"];
type Filter =
  | { column: string; value: string }
  | { column: string; values: string[] }
  | { column: string; pattern: string }
  | { or: string };
type Filters = Partial<Record<keyof Snapshot, readonly Filter[]>>;

async function loadTables<K extends keyof Snapshot>(
  client: Client,
  tables: readonly K[],
  section?: Section,
  filters: Filters = {},
): Promise<Pick<Snapshot, K>> {
  const entries = await Promise.all(
    tables.map(async (table) => {
      const rows: unknown[] = [];
      const tableFilters = filters[table] ?? [];
      if (
        tableFilters.some(
          (filter) => "values" in filter && !filter.values.length,
        )
      )
        return [table, rows];
      for (let offset = 0; ; offset += 1000) {
        let query = client.from(table).select(columns[table].join(","));
        if (table === "audit_log" && section === "to-verify")
          query = query.eq("entity_type", "cosing_lookup");
        if (
          table === "ingredient_drafts" &&
          (section === "ingredients" || section === "ai-drafts")
        )
          query = query.eq("status", "pending");
        for (const filter of tableFilters) {
          if ("or" in filter) query = query.or(filter.or);
          else if ("values" in filter)
            query = query.in(filter.column, filter.values);
          else if ("pattern" in filter)
            query = query.ilike(filter.column, filter.pattern);
          else query = query.eq(filter.column, filter.value);
        }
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

function validateId(id: string) {
  if (
    !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id)
  )
    notFound();
}

export async function loadSubmissionDetail(
  id: string,
): Promise<SubmissionDetailData> {
  validateId(id);
  const { client } = await requireCurator();
  const data = await loadTables(client, submissionDetailTables, undefined, {
    submissions: [{ column: "id", value: id }],
    submission_tokens: [{ column: "submission_id", value: id }],
    submission_jobs: [{ column: "submission_id", value: id }],
    submission_photos: [{ column: "submission_id", value: id }],
    audit_log: [{ column: "entity_id", value: id }],
  });
  if (!data.submissions.length) notFound();
  if (data.submission_photos.length) {
    const { data: signed, error } = await client.storage
      .from("product-submission-photos")
      .createSignedUrls(
        data.submission_photos.map((photo) => photo.storage_path),
        3600,
      );
    const urls = new Map(
      error ? [] : signed?.map((photo) => [photo.path, photo.signedUrl]),
    );
    data.submission_photos = data.submission_photos.map((photo) => ({
      ...photo,
      url: urls.get(photo.storage_path) || null,
    }));
  }
  return data;
}

export async function loadProductDetail(
  id: string,
): Promise<ProductDetailData> {
  validateId(id);
  const { client } = await requireCurator();
  const data = await loadTables(client, productDetailTables, undefined, {
    products: [{ column: "id", value: id }],
    product_formulas: [{ column: "product_id", value: id }],
    product_images: [{ column: "product_id", value: id }],
    audit_log: [{ column: "entity_id", value: id }],
  });
  if (!data.products.length) notFound();
  const items = await loadTables(client, ["product_ingredients"], undefined, {
    product_ingredients: [
      {
        column: "formula_id",
        values: data.product_formulas.map((formula) => formula.id),
      },
    ],
  });
  data.product_images = data.product_images.map((photo) => ({
    ...photo,
    url: client.storage.from("product-images").getPublicUrl(photo.storage_path)
      .data.publicUrl,
  }));
  return { ...data, ...items };
}

export async function loadBrandDetail(id: string): Promise<BrandDetailData> {
  validateId(id);
  const { client } = await requireCurator();
  const data = await loadTables(
    client,
    ["brands", "products", "audit_log"],
    undefined,
    {
      brands: [{ column: "id", value: id }],
      products: [{ column: "brand_id", value: id }],
      audit_log: [{ column: "entity_id", value: id }],
    },
  );
  if (!data.brands.length) notFound();
  return data;
}

export async function loadDraftDetail(id: string): Promise<DraftDetailData> {
  validateId(id);
  const { client } = await requireCurator();
  const data = await loadTables(
    client,
    ["ingredient_drafts", "ingredients", "ingredient_aliases", "functions"],
    undefined,
    {
      ingredient_drafts: [
        { column: "id", value: id },
        { column: "status", value: "pending" },
      ],
    },
  );
  if (!data.ingredient_drafts.length) notFound();
  return data;
}

async function loadIngredientData(
  id: string,
  activity: boolean,
): Promise<IngredientDetailData> {
  validateId(id);
  const { client } = await requireCurator();
  const filters: Filters = Object.fromEntries(
    ingredientChildTables.map((table) => [
      table,
      [{ column: "ingredient_id", value: id }],
    ]),
  );
  filters.ingredient_interactions = [
    { or: `ingredient_a_id.eq.${id},ingredient_b_id.eq.${id}` },
  ];
  filters.submission_tokens = [
    { or: `ingredient_id.eq.${id},suggested_ingredient_id.eq.${id}` },
  ];
  const data = await loadTables(
    client,
    ingredientDetailTables,
    undefined,
    filters,
  );
  const ingredient = data.ingredients.find((row) => row.id === id);
  if (!ingredient) notFound();
  const name = ingredient.inci_name.trim().replace(/[\\%_]/g, "\\$&");
  const [references, cache] = await Promise.all([
    loadTables(client, ["product_formulas", "submissions"], undefined, {
      product_formulas: [
        {
          column: "id",
          values: [
            ...new Set(data.product_ingredients.map((item) => item.formula_id)),
          ],
        },
      ],
      submissions: [
        {
          column: "id",
          values: [
            ...new Set(
              data.submission_tokens.map((token) => token.submission_id),
            ),
          ],
        },
      ],
    }),
    loadTables(client, ["audit_log"], undefined, {
      audit_log: [
        { column: "entity_type", value: "cosing_lookup" },
        { column: "after->>name", pattern: `%${name}%` },
      ],
    }),
  ]);
  cache.audit_log = cache.audit_log.filter(
    (row) =>
      String(row.after?.name).trim().toLowerCase() ===
      ingredient.inci_name.trim().toLowerCase(),
  );
  const products = await loadTables(client, ["products"], undefined, {
    products: [
      {
        column: "id",
        values: [
          ...new Set(
            references.product_formulas.map((formula) => formula.product_id),
          ),
        ],
      },
    ],
  });
  if (activity) {
    const draftIds = data.ingredient_drafts.map((draft) => draft.id);
    draftIds.forEach(validateId);
    const audit = await loadTables(client, ["audit_log"], undefined, {
      audit_log: [
        {
          or: [
            `entity_id.eq.${id}`,
            `after->>ingredient_id.eq.${id}`,
            `before->>ingredient_id.eq.${id}`,
            `after->>ingredient_a_id.eq.${id}`,
            `before->>ingredient_a_id.eq.${id}`,
            `after->>ingredient_b_id.eq.${id}`,
            `before->>ingredient_b_id.eq.${id}`,
            ...(draftIds.length
              ? [`entity_id.in.(${draftIds.join(",")})`]
              : []),
          ].join(","),
        },
      ],
    });
    cache.audit_log = [
      ...new Map(
        [...cache.audit_log, ...audit.audit_log].map((row) => [row.id, row]),
      ).values(),
    ].sort((a, b) => b.created_at.localeCompare(a.created_at));
  }
  return { ...data, ...references, ...products, ...cache };
}

export async function loadVerifyDetail(
  id: string,
): Promise<IngredientDetailData> {
  return loadIngredientData(id, false);
}

export async function loadIngredientDetail(
  id: string,
): Promise<IngredientDetailData> {
  return loadIngredientData(id, true);
}
