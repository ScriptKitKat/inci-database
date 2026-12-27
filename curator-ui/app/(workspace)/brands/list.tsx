"use client";
import { RpcForm } from "@/components/mutations";
import Link from "next/link";
import { useState } from "react";

import type { SectionData } from "@/lib/shared/section-data";

export function BrandsList({ data }: { data: SectionData<"brands"> }) {
  const [query, setQuery] = useState("");
  return (
    <>
      <span className="eyebrow">THE BRAND DIRECTORY</span>
      <h1>Brands</h1>
      <details className="panel">
        <summary>+ New Brand</summary>
        <RpcForm
          name="create_brand"
          fields={[
            { name: "p_name", label: "Name", required: true },
            { name: "p_website", label: "Website", type: "url" },
          ]}
          label="Create brand"
        />
      </details>
      <div className="toolbar">
        <input
          aria-label="Search brands"
          placeholder="Search brands…"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
        />
      </div>
      <table>
        <thead>
          <tr>
            <th>Brand</th>
            <th>Website</th>
            <th>Products</th>
          </tr>
        </thead>
        <tbody>
          {data.brands
            .filter((b) => b.name.toLowerCase().includes(query.toLowerCase()))
            .sort((a, b) => a.name.localeCompare(b.name))
            .map((b) => (
              <tr key={b.id}>
                <td>
                  <Link href={`/brands?id=${b.id}`}>{b.name}</Link>
                </td>
                <td>
                  {b.website && (
                    <a href={b.website} target="_blank" rel="noreferrer">
                      {b.website}
                    </a>
                  )}
                </td>
                <td>
                  {data.products.filter((p) => p.brand_id === b.id).length}
                </td>
              </tr>
            ))}
        </tbody>
      </table>
    </>
  );
}
