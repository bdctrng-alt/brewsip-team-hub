import { v1Caller } from "./v1.server";
import { fail } from "./db-error";
import type { PushGroup, PushState } from "./push";

/** null = this database has no notices yet (before SQL 95): the app then shows nothing about them. */
export async function readPushState(endpoint: string | null): Promise<PushState | null> {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_push_state", { _endpoint: endpoint });
  if (r.error?.code === "PGRST202") return null;
  fail(r.error, "Không tải được cài đặt thông báo.");
  return r.data as PushState;
}
export async function savePhone(d: {
  endpoint: string;
  p256dh: string;
  auth: string;
  agent: string;
}) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_push_save", {
    _endpoint: d.endpoint,
    _p256dh: d.p256dh,
    _auth: d.auth,
    _agent: d.agent,
  });
  fail(r.error, "Chưa bật được thông báo. Thử lại nhé.");
}
export async function removePhone(endpoint: string) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_push_remove", { _endpoint: endpoint });
  fail(r.error, "Chưa tắt được thông báo. Thử lại nhé.");
}
export async function savePushOff(off: PushGroup[]) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_push_prefs", { _off: off });
  fail(r.error, "Chưa lưu được. Thử lại nhé.");
}
export async function testPhone(endpoint: string) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_push_test", { _endpoint: endpoint });
  fail(r.error, "Chưa gửi thử được. Thử lại nhé.");
}
