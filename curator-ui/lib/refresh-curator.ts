import "server-only";
import { revalidatePath } from "next/cache";

export function refreshCuratorPages() {
  for (const path of ["/", "/ingredients", "/functions", "/brands", "/products", "/products/recent"]) revalidatePath(path);
  revalidatePath("/ingredients/[id]", "page");
  revalidatePath("/products/recent/[id]", "page");
}
