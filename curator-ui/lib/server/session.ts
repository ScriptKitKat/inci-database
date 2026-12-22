import "server-only";
import { createServerClient, type CookieOptions } from "@supabase/ssr";
import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { isCurator } from "@/lib/shared/workspace";

export async function sessionClient() {
  const store = await cookies();
  return createServerClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
    {
      cookies: {
        getAll: () => store.getAll(),
        setAll: (
          values: { name: string; value: string; options: CookieOptions }[],
        ) => {
          try {
            values.forEach(({ name, value, options }) =>
              store.set(name, value, options),
            );
          } catch {}
        },
      },
    },
  );
}
export async function requireCurator() {
  const client = await sessionClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/login");
  if (!isCurator(data.user)) redirect("/login?unauthorized=1");
  return { client, user: data.user };
}
