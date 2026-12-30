import { v1Caller } from "./v1.server";
import { fail } from "./db-error";
import type { InboxItem } from "./inbox";

export async function readInbox(): Promise<InboxItem[]> {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_approval_inbox");
  if (r.error) throw new Error("Không tải được danh sách việc cần duyệt.");
  return ((r.data as { items?: InboxItem[] } | null)?.items ?? []) as InboxItem[];
}

export async function markSeen(d: { store: string; kind: string; days: string[] }) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_inbox_seen", {
    _store: d.store,
    _kind: d.kind,
    _days: d.days,
  });
  fail(r.error, "Không tắt được thông báo. Tải lại trang rồi thử lại.");
  return { ok: true };
}
