"use client";
import { ActivityTimeline } from "@/components/ActivityTimeline";
import { DeleteRecord } from "@/components/DeleteRecord";
import { RpcForm } from "@/components/mutations";
import type { Snapshot } from "@/lib/shared/types";
import Link from "next/link";
import { BrandsList } from "./list";
export function BrandsWorkspace({ data, id }: { data: Snapshot; id?: string }) {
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
  return <BrandsList data={data} />;
}
