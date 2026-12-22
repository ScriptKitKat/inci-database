"use client";
import Link from "next/link";
import { useState } from "react";
import type { Snapshot } from "@/lib/shared/types";
import { RpcForm } from "@/components/mutations";
import { ActivityTimeline } from "@/components/ActivityTimeline";
import { DeleteRecord } from "@/components/DeleteRecord";
export function BrandsWorkspace({ data, id }: { data: Snapshot; id?: string }) {
  const [query, setQuery] = useState("");
  const brand = data.brands.find((b) => b.id === id);
  if (brand)
    return (
      <>
        <Link href="/brands">← All brands</Link>
        <h1>{brand.name}</h1>
        <section className="panel">
          <RpcForm
            key={brand.id}
            name="update_brand"
            params={{ p_id: brand.id }}
            fields={[
              {
                name: "p_name",
                label: "Name",
                value: brand.name,
                required: true,
              },
              {
                name: "p_website",
                label: "Website",
                type: "url",
                value: brand.website,
              },
            ]}
          />
        </section>
        <h2>Products</h2>
        {data.products
          .filter((p) => p.brand_id === brand.id)
          .map((p) => (
            <p key={p.id}>
              <Link href={`/products?id=${p.id}`}>{p.name}</Link>
            </p>
          ))}
        <DeleteRecord
          name="delete_brand"
          id={brand.id}
          label={brand.name}
          listHref="/brands"
          note="A brand can only be deleted after all of its products are deleted or moved."
        />
        <h2>Activity</h2>
        <ActivityTimeline data={data} entityId={brand.id} />
      </>
    );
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
