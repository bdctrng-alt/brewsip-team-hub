import type { z } from "zod";
import { createClient } from "@supabase/supabase-js";
import { setResponseHeader } from "@tanstack/react-start/server";
import { v1Caller } from "./v1.server";
import { PRODUCTION_PUBLISHABLE_KEY, PRODUCTION_URL, STAGING_URL, isStagingTarget } from "./access";
import type {
  AttendanceDay,
  AttendanceRecord,
  Kiosk,
  KioskCode,
  ScanStatus,
  dayInput,
  fixInput,
  kioskCreateInput,
  kioskTokenInput,
  myAttendanceInput,
  punchInput,
  scanInput,
} from "./attendance";

export const ATTENDANCE_LOCKED = "Chấm công đang khóa: cơ sở dữ liệu chưa có SQL 17.";

async function caller() {
  const ctx = await v1Caller();
  const c = await ctx.supabase.rpc("brewsip_schedule_contract");
  if (c.error || (c.data as number) < 17) throw new Error(ATTENDANCE_LOCKED);
  return ctx;
}
function fail(error: { message?: string } | null, message: string) {
  if (!error) return;
  // Database guards raise readable Vietnamese messages; keep them, never leak SQL details.
  const own = error.message && /[À-ỹ]/.test(error.message) ? error.message : "";
  throw new Error(own || message);
}
export async function scan(input: z.infer<typeof scanInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_attendance_scan", { _code: input.code });
  fail(r.error, "Không đọc được mã QR.");
  return r.data as ScanStatus;
}
export async function punch(input: z.infer<typeof punchInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_attendance_punch", {
    _code: input.code,
    _action: input.action,
  });
  fail(r.error, "Không chấm công được.");
  return r.data as AttendanceRecord;
}
export async function readDay(input: z.infer<typeof dayInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_attendance_day", {
    _store: input.store,
    _date: input.date,
  });
  fail(r.error, "Không tải được chấm công.");
  return r.data as AttendanceDay;
}
export async function fix(input: z.infer<typeof fixInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_attendance_fix", {
    _record: input.record,
    _assignment: input.assignment,
    _store: input.store,
    _employee: input.employee,
    _date: input.date,
    _in: input.check_in,
    _out: input.check_out,
    _reason: input.reason,
  });
  fail(r.error, "Không lưu được chấm công.");
  return { id: r.data as string };
}
export async function readMine(input: z.infer<typeof myAttendanceInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_my_attendance", { _from: input.from, _to: input.to });
  fail(r.error, "Không tải được chấm công của bạn.");
  return (r.data ?? []) as AttendanceRecord[];
}
export async function listKiosks() {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_kiosk_list");
  fail(r.error, "Không tải được máy quầy.");
  return (r.data ?? []) as Kiosk[];
}
export async function createKiosk(input: z.infer<typeof kioskCreateInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_kiosk_create", { _store: input.store, _name: input.name });
  fail(r.error, "Không tạo được máy quầy.");
  return { token: r.data as string };
}
export async function revokeKiosk(id: string) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_kiosk_revoke", { _id: id });
  fail(r.error, "Không thu hồi được.");
  return { ok: true };
}
/**
 * Counter screen: no session. The database is the one this build serves (a Staging build only
 * reaches Staging, and only when Staging is configured); the secret link decides the store.
 */
export async function kioskCode(input: z.infer<typeof kioskTokenInput>) {
  setResponseHeader("Cache-Control", "no-store");
  let url = PRODUCTION_URL;
  let key = PRODUCTION_PUBLISHABLE_KEY;
  if (input.staging) {
    const sk = process.env["BREWSIP_STAGING_PUBLISHABLE_KEY"];
    if (!isStagingTarget(process.env["BREWSIP_STAGING_URL"], sk))
      throw new Error("Máy chủ chưa cấu hình Staging.");
    url = STAGING_URL;
    key = sk!;
  }
  const supabase = createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { fetch: (i, init) => fetch(i, { ...init, signal: AbortSignal.timeout(8000) }) },
  });
  const r = await supabase.rpc("brewsip_kiosk_code", { _token: input.token });
  fail(r.error, "Không tải được mã QR.");
  return r.data as KioskCode;
}
