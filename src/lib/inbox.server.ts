import { v1Caller } from "./v1.server";
import type { InboxItem } from "./inbox";

export async function readInbox(): Promise<InboxItem[]> {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_approval_inbox");
  if (r.error) throw new Error("Không tải được danh sách việc cần duyệt.");
  return ((r.data as { items?: InboxItem[] } | null)?.items ?? []) as InboxItem[];
}
