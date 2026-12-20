import { v1Caller } from "./v1.server";
import type { InboxItem } from "./inbox";

/** Empty when the database does not have SQL 44 yet, so Tổng quan keeps working. */
export async function readInbox(): Promise<InboxItem[]> {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_approval_inbox");
  if (r.error) return [];
  return ((r.data as { items?: InboxItem[] } | null)?.items ?? []) as InboxItem[];
}
