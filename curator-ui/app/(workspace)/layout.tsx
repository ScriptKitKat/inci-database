import Link from "next/link";
import type { ReactNode } from "react";
import { requireCurator } from "@/lib/server/session";
import { signOut } from "@/app/actions";
export default async function WorkspaceLayout({
  children,
}: {
  children: ReactNode;
}) {
  const { client, user } = await requireCurator();
  const counts = await Promise.all([
    client
      .from("submissions")
      .select("id", { count: "exact", head: true })
      .eq("status", "ready"),
    client
      .from("ingredients")
      .select("id", { count: "exact", head: true })
      .is("verified_at", null)
      .is("merged_into_id", null),
    client
      .from("ingredient_drafts")
      .select("id", { count: "exact", head: true })
      .eq("status", "pending"),
  ]);
  const sections = [
    ["submissions", "Submissions"],
    ["to-verify", "To Verify"],
    ["ai-drafts", "AI Drafts"],
    ["products", "Products"],
    ["brands", "Brands"],
    ["ingredients", "Ingredients"],
    ["activity", "Activity"],
  ];
  return (
    <div className="workspace">
      <aside className="sidebar">
        <Link href="/submissions" className="wordmark">
          glowly<span>CURATOR WORKSPACE</span>
        </Link>
        <nav>
          {sections.map(([path, label], i) => (
            <Link key={path} href={`/${path}`}>
              {label}
              {i < 3 && <span className="chip">{counts[i].count ?? 0}</span>}
            </Link>
          ))}
        </nav>
        <footer>
          <small>{user.email}</small>
          <form action={signOut}>
            <button>Sign out</button>
          </form>
        </footer>
      </aside>
      <main className="main">{children}</main>
    </div>
  );
}
