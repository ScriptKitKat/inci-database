"use client";
import {
  ingredientAliasGroups,
  ingredientAliases,
  ingredientDisplayName,
} from "@/lib/shared/workspace";
import Link from "next/link";
import { useState } from "react";
import type { Snapshot } from "@/lib/shared/types";
import { ingredientRows } from "@/lib/shared/workspace";
import { RpcForm } from "@/components/mutations";
import { IngredientEditor } from "@/components/IngredientEditor";
export function IngredientsWorkspace({
  data,
  id,
}: {
  data: Snapshot;
  id?: string;
}) {
  const [query, setQuery] = useState("");
  const [filter, setFilter] = useState("all");
  const [sort, setSort] = useState("unrated");
  const selected = data.ingredients.find((i) => i.id === id);
  if (selected)
    return (
      <>
        <Link href="/ingredients">← All ingredients</Link>
        <IngredientEditor key={selected.id} ingredient={selected} data={data} />
      </>
    );
  const aliasGroups = ingredientAliasGroups(data.ingredient_aliases);
  const rows = ingredientRows(data, query, filter, sort);
  return (
    <>
      <span className="eyebrow">THE INGREDIENT LIBRARY</span>
      <h1>Ingredients</h1>
      <p className="lede">Identity, evidence, and the details worth sharing.</p>
      <details className="panel">
        <summary>+ New Ingredient</summary>
        <RpcForm
          name="create_ingredient"
          fields={[
            { name: "p_inci_name", label: "INCI name", required: true },
            { name: "p_cosing_ref_no", label: "CosIng reference" },
            { name: "p_cas_no", label: "CAS number" },
            { name: "p_ec_no", label: "EC number" },
          ]}
          label="Create ingredient"
        />
      </details>
      <div className="toolbar">
        <input
          aria-label="Search ingredients"
          placeholder="Search INCI names and aliases…"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
        />
        <select
          aria-label="Ingredient filter"
          value={filter}
          onChange={(e) => setFilter(e.target.value)}
        >
          <option value="all">All</option>
          <option value="verified">Verified</option>
          <option value="unverified">Unverified</option>
          <option value="pending">Has pending draft</option>
          <option value="merged">Merged</option>
        </select>
        <select
          aria-label="Sort ingredients"
          value={sort}
          onChange={(e) => setSort(e.target.value)}
        >
          <option value="unrated">Unrated first</option>
          <option value="alphabetical">Alphabetical (A–Z)</option>
          <option value="newest">Time created · newest</option>
          <option value="oldest">Time created · oldest</option>
        </select>
      </div>
      <table>
        <thead>
          <tr>
            <th>INCI name</th>
            <th>Verification</th>
            <th>Rating</th>
            <th>Created</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((i) => (
            <tr key={i.id}>
              <td>
                <Link href={`/ingredients?id=${i.id}`}>
                  {ingredientDisplayName(i.inci_name)}
                </Link>
                <small>
                  {ingredientAliases(aliasGroups.get(i.id) ?? [], i.id, query)
                    .map((a) => ingredientDisplayName(a.alias))
                    .join(" · ")}
                </small>
              </td>
              <td>
                <span className="chip">
                  {i.merged_into_id
                    ? "Merged"
                    : i.verified_at
                      ? "Verified"
                      : "Unverified"}
                </span>
              </td>
              <td>
                {data.ingredient_profiles.find((p) => p.ingredient_id === i.id)
                  ?.rating ?? "unrated"}
              </td>
              <td>{new Date(i.created_at).toLocaleDateString()}</td>
            </tr>
          ))}
        </tbody>
      </table>
      {!rows.length && <p className="empty">No matching ingredients.</p>}
    </>
  );
}
