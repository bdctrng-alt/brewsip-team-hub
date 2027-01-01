import type { z } from "zod";
import { createClient } from "@supabase/supabase-js";
import { setResponseHeader } from "@tanstack/react-start/server";
import { v1Caller } from "./v1.server";
import { contractOf } from "./contract.server";
import { otReasonText } from "./attendance";
import { PRODUCTION_PUBLISHABLE_KEY, PRODUCTION_URL, STAGING_URL, isStagingTarget } from "./access";
import type {
  AttendanceDay,
  lateLevelInput,
  earlyInput,
  AttendanceRecord,
  Kiosk,
  KioskCode,
  ScanStatus,
  dayInput,
  rangeInput,
  fixInput,
  kioskCreateInput,
  kioskTokenInput,
  leaveInput,
  noShowInput,
  monthSummaryInput,
  myAttendanceInput,
  OnShift,
  onShiftInput,
  otInput,
  approveHoursInput,
  voidPunchInput,
  approveHoursManyInput,
  otNoteInput,
  TimesheetRow,
  punchInput,
  scanInput,
  openScanInput,
} from "./attendance";
import { fail } from "./db-error";
import { runBulk } from "./bulk";

export const ATTENDANCE_LOCKED =
  "Chấm công đang khóa: ứng dụng đang được cập nhật. Báo Owner nếu kéo dài.";

async function caller() {
  const ctx = await v1Caller();
  const c = await contractOf(ctx, "brewsip_schedule_contract");
  if (c.error || (c.data as number) < 17) throw new Error(ATTENDANCE_LOCKED);
  return ctx;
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
    _note: input.note || null,
    ...(input.action === "out" ? { _reasons: input.reasons ?? [] } : {}),
    ...(input.action === "out" && input.stock ? { _stock: input.stock } : {}),
  });
  fail(r.error, "Không chấm công được.");
  const rec = r.data as AttendanceRecord;
  // Vào ca opens today's shift checklists of the store (Owner spec, phase 3). Best effort: the
  // check-in already succeeded, so a store without shift templates just opens nothing.
  let checklists = 0;
  if (input.action === "in" && rec.store_id) {
    try {
      const ops = await import("./operations.server");
      checklists = (await ops.startDayRuns({ store_id: rec.store_id, run_date: rec.date })).count;
    } catch {
      checklists = 0;
    }
  }
  return { ...rec, checklists_opened: checklists } as AttendanceRecord & {
    checklists_opened: number;
  };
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
export async function readRange(input: z.infer<typeof rangeInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_attendance_range", {
    _store: input.store,
    _from: input.from,
    _to: input.to,
  });
  fail(r.error, "Không tải được chấm công.");
  return (r.data ?? []) as AttendanceDay[];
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
  const id = r.data as string;
  if (input.ot !== null) {
    try {
      await approveOt({ record: id, minutes: input.ot, reason: "" });
    } catch (e) {
      // The hours are in; only the overtime is left, with its own button on the card.
      return { id, ot_error: e instanceof Error ? e.message : "Không lưu được tăng ca." };
    }
  }
  return { id, ot_error: "" };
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
export async function unbindKiosk(id: string) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_kiosk_unbind", { _id: id });
  fail(r.error, "Không mở khóa được máy quầy.");
  return { ok: true };
}
/** No session: the database this build serves (a Staging build only reaches Staging, when configured). */
function publicClient(staging: boolean) {
  setResponseHeader("Cache-Control", "no-store");
  let url = PRODUCTION_URL;
  let key = PRODUCTION_PUBLISHABLE_KEY;
  if (staging) {
    const sk = process.env["BREWSIP_STAGING_PUBLISHABLE_KEY"];
    if (!isStagingTarget(process.env["BREWSIP_STAGING_URL"], sk))
      throw new Error("Máy chủ chưa cấu hình Staging.");
    url = STAGING_URL;
    key = sk!;
  }
  return createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { fetch: (i, init) => fetch(i, { ...init, signal: AbortSignal.timeout(8000) }) },
  });
}
/** Counter screen: the secret link decides the store. */
export async function kioskCode(input: z.infer<typeof kioskTokenInput>) {
  const supabase = publicClient(input.staging);
  const r = await supabase.rpc("brewsip_kiosk_code", {
    _token: input.token,
    _device: input.device,
  });
  fail(r.error, "Không tải được mã QR.");
  return r.data as KioskCode;
}

/** A code scanned by someone who still has to log in: prove now that it was opened in time (SQL 57). */
export async function openScan(input: z.infer<typeof openScanInput>) {
  const r = await publicClient(input.staging).rpc("brewsip_attendance_open", { _code: input.code });
  fail(r.error, "Không đọc được mã QR.");
  return { ticket: r.data as string };
}

export async function approveOt(input: z.infer<typeof otInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_attendance_ot", {
    _record: input.record,
    _minutes: input.minutes,
    _reason: otReasonText(input.minutes, input.reason),
  });
  fail(r.error, "Không lưu được tăng ca.");
  return { ok: true };
}
export async function approveHours(input: z.infer<typeof approveHoursInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_attendance_approve", {
    _record: input.record,
    _minutes: input.minutes,
    _note: input.note,
  });
  fail(r.error, "Không duyệt được giờ.");
  return { ok: true };
}
export async function voidPunch(input: z.infer<typeof voidPunchInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_attendance_void", {
    _record: input.record,
    _void: input.void,
  });
  fail(r.error, input.void ? "Không hủy được lượt này." : "Không khôi phục được lượt này.");
  return { ok: true };
}
/** "Duyệt nhiều một lần": the full time of each off-schedule punch, each through the same database check. */
export async function approveHoursMany(input: z.infer<typeof approveHoursManyInput>) {
  const { supabase } = await caller();
  return runBulk(input.items, async ({ id, minutes }) => {
    const r = await supabase.rpc("brewsip_attendance_approve", {
      _record: id,
      _minutes: minutes,
      _note: "",
    });
    fail(r.error, "Không duyệt được giờ.");
  });
}
export async function saveOtNote(input: z.infer<typeof otNoteInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_attendance_ot_note", {
    _record: input.record,
    _note: input.note,
  });
  fail(r.error, "Không lưu được lý do.");
  return { ok: true };
}
export async function markLateLevel(input: z.infer<typeof lateLevelInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_attendance_late_level", {
    _record: input.record,
    _level: input.level,
    _note: input.note,
  });
  fail(r.error, "Không lưu được.");
  return { ok: true };
}
export async function markEarly(input: z.infer<typeof earlyInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_attendance_early", {
    _record: input.record,
    _status: input.status,
    _reason: input.reason,
  });
  fail(r.error, "Không lưu được.");
  return { ok: true };
}
export async function markLeave(input: z.infer<typeof leaveInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_attendance_leave", {
    _assignment: input.assignment,
    _reason: input.reason ?? "",
  });
  fail(r.error, "Không lưu được nghỉ có phép.");
  return { ok: true };
}
export async function markNoShow(input: z.infer<typeof noShowInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_attendance_no_show", {
    _assignment: input.assignment,
    _mark: input.mark,
    _note: input.note,
  });
  fail(r.error, "Không lưu được tự ý bỏ ca.");
  return { ok: true };
}
export async function monthSummary(input: z.infer<typeof monthSummaryInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_timesheet_from_attendance", {
    _store: input.store,
    _month: input.month,
  });
  fail(r.error, "Không lấy được số liệu chấm công.");
  return (r.data ?? []) as TimesheetRow[];
}
export async function onShift(input: z.infer<typeof onShiftInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_on_shift", { _store: input.store });
  // Before SQL 18 nobody is required to check in first.
  if (r.error) return { on_shift: false, required: false } as OnShift;
  return (r.data ?? { on_shift: false, required: false }) as OnShift;
}
