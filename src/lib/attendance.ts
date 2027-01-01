import { z } from "zod";
import { BULK_MAX } from "./bulk";
import { reasonSchema, type Reason, type Slot } from "./checklist";

// Chấm công bằng mã QR ở quầy (Owner spec 2026-12-17, SQL 17). The database checks the code,
// the store, the freshness (SQL 57: 1 minute to open a code) and every permission; these are its shapes.

export type Correction = {
  old_in: string | null;
  old_out: string | null;
  new_in: string | null;
  new_out: string | null;
  reason: string;
  by: string;
  at: string;
};
export type LateAsked = "early" | "short" | "none";
export type LateChoices = {
  used: number;
  limit: number;
  short: number | null;
  none: number | null;
};
export type AttendanceRecord = {
  id: string;
  store_id?: string;
  employee_id: string;
  date: string;
  assignment_id: string | null;
  shift_name: string | null;
  start: string | null;
  end: string | null;
  check_in: string | null;
  check_out: string | null;
  in_source: "qr" | "manual" | null;
  out_source: "qr" | "manual" | null;
  /** Time filled in by "nối ca" (SQL 39): back-to-back shifts need no punch in between. */
  auto_in?: boolean;
  auto_out?: boolean;
  late_minutes: number;
  late: boolean;
  /** SQL 119: Quản lý or above at this store. They make their own schedule, so nobody decides their overtime
   *  or late arrivals; what was decided before stays. */
  own_hours?: boolean;
  /** Manager's call on a late check-in (SQL 37): có phép / không phép (violation filed). */
  late_status?: "excused" | "unexcused" | null;
  late_reason?: string | null;
  late_by_name?: string | null;
  late_violation_id?: string | null;
  /** SQL 86: when the person asked to come late (Zalo group), picked by the manager. Null = marked before that. */
  late_asked?: LateAsked | null;
  /** Points taken for this late arrival; null when none. */
  late_points?: number | null;
  /** What each level would cost for these minutes; used = point-free ones of the month, without this one. */
  late_choices?: LateChoices | null;
  /** SQL 51: Ra ca before the shift end. Over 10 minutes needs the staff reason (early_note) and a manager's
   *  "Cho phép" / "Không cho phép" (violation filed). */
  early_minutes?: number;
  early?: boolean;
  early_note?: string | null;
  early_status?: "excused" | "unexcused" | null;
  early_reason?: string | null;
  early_by_name?: string | null;
  early_violation_id?: string | null;
  paid_minutes: number;
  /** Overtime a manager approved (SQL 18); absent on SQL 17. */
  ot_minutes?: number;
  ot_reason?: string | null;
  /** SQL 45: ot_minutes came from the automatic rule (≤10 minutes outside the shift, no manager needed). */
  ot_auto?: boolean;
  /** SQL 47: the staff member's own explanation of the extra time, for the manager deciding overtime. */
  ot_note?: string | null;
  ot_note_at?: string | null;
  forgot_out: boolean;
  /** SQL 54: off-schedule minutes count only once a manager approves them; a missing Ra ca pays 0. */
  pay_status?: "pending" | "approved" | "refused" | null;
  pay_note?: string | null;
  pay_by_name?: string | null;
  /** SQL 59, off-schedule punches: meals paid for the stretch of work this punch belongs to. */
  meals?: number;
  /** SQL 54: the viewer's own record (not the Owner's): someone else has to decide. */
  self?: boolean;
  corrections: Correction[];
  name?: string;
};
export type LeavingTask = {
  id: string;
  label: string;
  slot: Slot;
  date: string;
  transferable: boolean;
  /** Given to this person by name. */
  personal: boolean;
  /** Its shift is over: already handed over. */
  moved: boolean;
  done: boolean;
};
/** slot = the running shift that ends with this person: what is left goes to the next shift at Ra ca. */
export type Leaving = { slot: Slot | null; tasks: LeavingTask[] };
export type LeavingReasons = Record<string, { reason?: Reason; note: string } | undefined>;
export const reasonMissing = (v: LeavingReasons[string]) =>
  !v?.reason || (v.reason === "other" && !v.note.trim());
export type ScanStatus = {
  store_name: string;
  /** SQL 48: when the scanned code was on the counter screen (= the time Vào ca / Ra ca will use). */
  code_at?: string;
  /** SQL 57: proof that the code was opened in time; good for 10 minutes. Never put it in a link. */
  ticket?: string;
  /** SQL 50: minutes outside the shift if the person leaves now, and the limit before a reason is required. */
  out_outside?: number;
  /** SQL 51: minutes before the shift end if the person leaves now. */
  out_early?: number;
  note_after?: number;
  /** SQL 110: leaving more than this many minutes early needs a reason (0 = from 1 minute on). */
  early_after?: number;
  open: AttendanceRecord | null;
  /** SQL 61: checklist work to explain before Ra ca. */
  leaving?: Leaving;
  /** SQL 73: this store keeps stock, so Ra ca needs "đã ghi đủ". */
  stock?: boolean;
  /** SQL 73: the last person of the evening, and nobody sent the closing count. */
  count_first?: boolean;
  today: { shift_name: string; start: string; end: string; done: boolean }[];
};
export type DayShift = {
  assignment_id: string;
  employee_id: string;
  name: string;
  shift_name: string;
  start: string;
  end: string;
  started: boolean;
  ended: boolean;
  /** "Nghỉ có phép" reason (SQL 18). */
  leave_reason?: string | null;
  /** SQL 84: marked "Tự ý bỏ ca", or what marking it would cost. Null/absent = the button does not apply. */
  no_show?: {
    marked: boolean;
    /** Another no-show within 3 months. */
    repeat: boolean;
    points: number | null;
    note?: string | null;
    by_name?: string | null;
  } | null;
  record: AttendanceRecord | null;
};
export type VoidedPunch = {
  id: string;
  name: string;
  check_in: string;
  check_out: string | null;
  by_name: string | null;
  at: string;
  self: boolean;
};
export type AttendanceDay = {
  date: string;
  shifts: DayShift[];
  unscheduled: AttendanceRecord[];
  /** SQL 118: off-schedule punches cancelled as a mistake; the times are kept. Absent before that SQL. */
  voided?: VoidedPunch[];
  employees: { id: string; name: string }[];
};
export type Kiosk = {
  id: string;
  store_id: string;
  store_name: string;
  name: string;
  created_at: string;
  revoked_at: string | null;
  last_seen_at: string | null;
  /** When the link was locked to the first device that opened it (SQL 21); null = not locked yet. */
  bound_at?: string | null;
};
export type KioskCode = {
  store_name: string;
  device_name: string;
  code: string;
  seconds_left: number;
};

/** A code from the counter, or the ticket the server gave for it (the code plus a second signature, SQL 57). */
const code = z
  .string()
  .regex(/^[0-9a-f-]{36}\.\d{1,12}\.[0-9a-f]{16}(\.[0-9a-f]{16})?$/, "Mã QR không đúng");
export const scanInput = z.object({ code });
export const openScanInput = z.object({ code, staging: z.boolean() });
/** What Quản lý read when the last one out chose "Vẫn ra ca" with the closing count missing. */
export const NO_COUNT = "không ghi lý do";
export const punchInput = z.object({
  code,
  action: z.enum(["in", "out"]),
  /** SQL 50: reason for leaving more than 10 minutes outside the shift (required by the database then). */
  note: z.string().trim().max(500, "Tối đa 500 ký tự").optional(),
  /** SQL 61, Ra ca: why checklist work was left. The database refuses Ra ca when one is missing. */
  reasons: z
    .array(z.object({ task: z.uuid(), reason: reasonSchema, note: z.string().trim().max(1000) }))
    .max(200)
    .optional(),
  /** SQL 73, Ra ca: everything is written down in Kho hàng; no_count = why the closing count was skipped. */
  stock: z.object({ done: z.literal(true), no_count: z.string().trim().max(500) }).optional(),
});
type OutMinutes = Pick<ScanStatus, "out_outside" | "out_early" | "note_after" | "early_after">;
/** SQL 51, 110: Ra ca now is before the shift end, so the reason asked for is about leaving early. */
export function outIsEarly(s: OutMinutes | null | undefined) {
  return !!s && (s.out_early ?? 0) > (s.early_after ?? s.note_after ?? 10);
}
/** SQL 50: … or it is more than `note_after` minutes outside the shift. Both need a reason. */
export function outNeedsNote(s: OutMinutes | null | undefined) {
  return !!s && (outIsEarly(s) || (s.out_outside ?? 0) > (s.note_after ?? 10));
}
export const dayInput = z.object({ store: z.uuid(), date: z.iso.date() });
export const rangeInput = z.object({ store: z.uuid(), from: z.iso.date(), to: z.iso.date() });
export const fixInput = z
  .object({
    record: z.uuid().nullable(),
    assignment: z.uuid().nullable(),
    store: z.uuid(),
    employee: z.uuid().nullable(),
    date: z.iso.date().nullable(),
    check_in: z.iso.datetime({ offset: true }),
    check_out: z.iso.datetime({ offset: true }).nullable(),
    reason: z.string().trim().min(1, "Cần ghi lý do sửa").max(500),
    /** Overtime decided in the same save (0 = not paid); null = leave it as it is. */
    ot: z.number().int().min(0).max(720).nullable().default(null),
  })
  .refine((v) => !v.check_out || v.check_out > v.check_in, {
    message: "Giờ ra phải sau giờ vào",
    path: ["check_out"],
  });
export const kioskCreateInput = z.object({
  store: z.uuid(),
  name: z.string().trim().min(1).max(60),
});
export const kioskTokenInput = z.object({
  token: z.string().regex(/^[A-Za-z0-9_-]{20,100}$/, "Link máy quầy không đúng"),
  /** Random key kept in the counter browser; the link is locked to the first one seen. */
  device: z.string().regex(/^[A-Za-z0-9_-]{32,100}$/, "Trình duyệt này không lưu được khóa máy"),
  staging: z.boolean(),
});
export const myAttendanceInput = z.object({ from: z.iso.date(), to: z.iso.date() });

/**
 * The ticket stays in this browser tab (survives the login page, not a copied link), so a code that
 * was opened in time still works after logging in or typing a reason. Null when there is none.
 */
const TICKET_KEY = "brewsip-scan-ticket";
export function saveTicket(scanned: string, ticket: string | null | undefined) {
  if (!ticket || !ticket.startsWith(`${scanned}.`)) return;
  try {
    sessionStorage.setItem(TICKET_KEY, ticket);
  } catch {
    // Storage blocked: the plain code still works for its first minute.
  }
}
export function codeToSend(scanned: string) {
  try {
    const ticket = sessionStorage.getItem(TICKET_KEY);
    if (scanned && ticket?.startsWith(`${scanned}.`)) return ticket;
  } catch {
    // Same as above.
  }
  return scanned;
}
/** The QR holds a link to the app's Chấm công page, so any phone camera can open it. */
export function qrLink(origin: string, code: string) {
  return `${origin}/cham-cong?c=${encodeURIComponent(code)}`;
}
export function hm(iso: string | null) {
  if (!iso) return "—";
  return new Intl.DateTimeFormat("vi-VN", {
    timeZone: "Asia/Ho_Chi_Minh",
    hour: "2-digit",
    minute: "2-digit",
  }).format(new Date(iso));
}
export function hoursText(minutes: number) {
  const h = Math.floor(minutes / 60);
  const m = minutes % 60;
  return m ? `${h} giờ ${m} phút` : `${h} giờ`;
}
/** "2026-12-21" + "07:05" (Hà Nội) → ISO with +07:00, for the manager's fix form. */
export function vnIso(date: string, time: string) {
  return `${date}T${time}:00+07:00`;
}
/** ISO → "HH:MM" in Hà Nội, for prefilling time inputs. */
export function vnTime(iso: string | null) {
  if (!iso) return "";
  return new Intl.DateTimeFormat("en-GB", {
    timeZone: "Asia/Ho_Chi_Minh",
    hour: "2-digit",
    minute: "2-digit",
    hourCycle: "h23",
  }).format(new Date(iso));
}

// ───────────── SQL 18: bảng công tháng, tăng ca, nghỉ có phép, chỉ người trong ca tick ─────────────
export type TimesheetRow = {
  employee_id: string;
  full_name: string;
  hours: number;
  ot_hours: number;
  late_count: number;
  late_minutes: number;
  unexcused_absences: number;
  approved_leave_days: number;
  forgot_out: number;
  /** SQL 54: check-ins still waiting for a manager (hours not final); `self` = the viewer's own row. */
  pending?: number;
  self?: boolean;
  records: number;
  shifts: number;
};
export type OnShift = { on_shift: boolean; required: boolean };
export const otInput = z.object({
  record: z.uuid(),
  minutes: z.number().int().min(0, "Số phút không hợp lệ").max(720, "Tối đa 720 phút"),
  /** Optional since 2026-12-20 (Owner): empty → a standard text, see otReasonText. */
  reason: z.string().trim().max(500),
});
const OT_APPROVED = "Quản lý duyệt tăng ca";
const OT_REFUSED = "Quản lý không tính tăng ca";
/** The database needs a non-empty ot_reason (it marks "decided"); fill a standard one when the manager writes none. */
export function otReasonText(minutes: number, reason: string) {
  return reason.trim() || (minutes > 0 ? OT_APPROVED : OT_REFUSED);
}
export function isDefaultOtReason(reason: string | null | undefined) {
  return reason === OT_APPROVED || reason === OT_REFUSED;
}
/** SQL 54: minutes a manager accepts on an off-schedule record (0 = not paid). */
export const approveHoursInput = z.object({
  record: z.uuid(),
  minutes: z.number().int().min(0, "Số phút không hợp lệ").max(100000),
  note: z.string().trim().max(400, "Tối đa 400 ký tự"),
});
export const voidPunchInput = z.object({ record: z.uuid(), void: z.boolean() });
export const approveHoursManyInput = z.object({
  items: z
    .array(z.object({ id: z.uuid(), minutes: z.number().int().min(1).max(100000) }))
    .min(1)
    .max(BULK_MAX),
});
export const otNoteInput = z.object({
  record: z.uuid(),
  note: z.string().trim().min(1, "Cần ghi lý do").max(500, "Tối đa 500 ký tự"),
});
export const earlyInput = z.object({
  record: z.uuid(),
  status: z.enum(["excused", "unexcused", "clear"]),
  reason: z.string().trim().max(500),
});
export const lateLevelInput = z.object({
  record: z.uuid(),
  level: z.enum(["early", "short", "none", "clear"]),
  note: z.string().trim().max(500),
});
/** Owner 2026-12-28: asked this many minutes before the shift = no points. */
export const LATE_LEAD = 30;
/** The three levels for a late check-in, each with the message times it covers and what it costs. */
export function lateLevels(start: string, c: LateChoices) {
  const edge = clockMinus(start, LATE_LEAD);
  const full = c.used >= c.limit;
  return [
    {
      level: "early" as const,
      title: `Xin trước từ ${LATE_LEAD} phút`,
      when: `nhắn lúc ${edge} hoặc sớm hơn`,
      points: full ? c.short : 0,
      note: full
        ? `đã hết ${c.limit} lần không trừ điểm trong tháng, tính như xin gấp`
        : `lần thứ ${c.used + 1} trong ${c.limit} lần của tháng`,
    },
    {
      level: "short" as const,
      title: `Xin gấp, dưới ${LATE_LEAD} phút`,
      when: `nhắn sau ${edge}, trước ${start}`,
      points: c.short,
      note: "",
    },
    {
      level: "none" as const,
      title: "Đến giờ làm mới xin, hoặc không xin",
      when: `nhắn từ ${start} trở đi`,
      points: c.none,
      note: "",
    },
  ];
}
/** "07:00" minus 30 minutes → "06:30". */
function clockMinus(time: string, minutes: number) {
  const at = Number(time.slice(0, 2)) * 60 + Number(time.slice(3, 5)) - minutes;
  const m = (at + 1440) % 1440;
  return `${String(Math.floor(m / 60)).padStart(2, "0")}:${String(m % 60).padStart(2, "0")}`;
}
export function lateAskedText(r: Pick<AttendanceRecord, "late_status" | "late_asked">) {
  if (r.late_asked === "early")
    return r.late_status === "excused"
      ? `xin trước từ ${LATE_LEAD} phút`
      : "có xin trước nhưng đã hết số lần trong tháng";
  if (r.late_asked === "short") return "xin gấp";
  if (r.late_asked === "none") return "không xin trước giờ vào ca";
  return r.late_status === "excused" ? "có phép" : "không phép";
}
export const leaveInput = z.object({
  assignment: z.uuid(),
  reason: z.string().trim().max(500).nullable(),
});
export const noShowInput = z.object({
  assignment: z.uuid(),
  mark: z.boolean(),
  note: z.string().trim().max(500, "Tối đa 500 ký tự"),
});
export const monthSummaryInput = z.object({
  store: z.uuid(),
  month: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/, "Tháng không hợp lệ"),
});
export const onShiftInput = z.object({ store: z.uuid() });

/** The counter device's own random key, kept in this browser (SQL 21 locks a link to it). */
export const KIOSK_DEVICE_KEY = "brewsip-kiosk-device";
export function kioskDeviceKey(storage: Pick<Storage, "getItem" | "setItem">, random: Uint8Array) {
  const old = storage.getItem(KIOSK_DEVICE_KEY);
  if (old && /^[A-Za-z0-9_-]{32,100}$/.test(old)) return old;
  const key = Array.from(
    random,
    (b) => "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"[b & 63],
  ).join("");
  storage.setItem(KIOSK_DEVICE_KEY, key);
  return key;
}

/** Whole minutes between Vào ca and Ra ca (0 while still working). */
export function workedMinutes(r: AttendanceRecord) {
  if (!r.check_in || !r.check_out) return 0;
  return Math.floor((Date.parse(r.check_out) - Date.parse(r.check_in)) / 60000);
}
export type PendingItem = {
  /** The card on that day: the scheduled shift, or the punch itself when off schedule. */
  id: string;
  date: string;
  name: string;
  what: string;
};

/** Minutes worked outside the shift times that a manager has not decided on yet (0 = nothing). */
/** Owner 2026-12-20: up to 10 minutes outside the shift is approved automatically (SQL 45); "Duyệt tăng ca"
 *  only after Ra ca when it is more than 10 minutes (or a manager already decided, so it can be changed).
 *  Not while the person is still working. */
export function canDecideOt(r: AttendanceRecord | null | undefined) {
  if (!r?.check_in || !r.check_out || !r.assignment_id) return false;
  if (r.ot_reason) return true;
  if (r.own_hours) return false;
  const raw = Math.round((Date.parse(r.check_out) - Date.parse(r.check_in)) / 60000);
  return raw - r.paid_minutes > 10;
}
/** Minutes outside the shift times (early arrival + late leaving) on a finished, scheduled record. */
export function outsideMinutes(r: AttendanceRecord | null | undefined) {
  if (!r?.check_in || !r.check_out || !r.assignment_id) return 0;
  const raw = Math.round((Date.parse(r.check_out) - Date.parse(r.check_in)) / 60000);
  return Math.max(0, raw - r.paid_minutes);
}
/** The same minutes for times still being typed ("HH:MM", one day), before anything is saved. */
export function outsideOf(
  shift: { start: string; end: string } | null | undefined,
  tin: string,
  tout: string,
) {
  if (!shift || !tin || !tout) return 0;
  const min = (t: string) => Number(t.slice(0, 2)) * 60 + Number(t.slice(3, 5));
  const [a, b, s, e] = [min(tin), min(tout), min(shift.start), min(shift.end)];
  if (b <= a) return 0;
  return b - a - Math.max(0, Math.min(b, e) - Math.max(a, s));
}
/**
 * Owner 2026-12-26: a manager who types the hours has already checked them, so overtime is decided in
 * that same save instead of being asked again. "ask" = show the tick; otherwise `ot` is sent as it is.
 */
export function otOnFix(r: AttendanceRecord | null | undefined, extra: number) {
  // Same hours outside the shift as before: an earlier decision stays.
  if (r?.ot_reason && extra === outsideMinutes(r)) return { ask: false, ot: null };
  if (extra > 10 && !r?.own_hours) return { ask: true, ot: null };
  // Hours corrected down: what was approved before cannot stay above what was worked.
  const before = r?.ot_reason ? (r.ot_minutes ?? 0) : 0;
  return { ask: false, ot: before > extra ? extra : null };
}
/** Owner 2026-12-20 (SQL 47): the staff member explains extra time over 10 minutes until a manager decides. */
export function canWriteOtNote(r: AttendanceRecord | null | undefined) {
  return !!r && !r.own_hours && !r.ot_reason && outsideMinutes(r) > 10;
}
/** Late and it matters to a manager: already marked, or still to be marked (never for Quản lý, SQL 119). */
export function lateCounts(r: AttendanceRecord | null | undefined) {
  return !!r?.late && (!!r.late_status || !r.own_hours);
}
function unapprovedExtra(r: AttendanceRecord) {
  if (r.own_hours || !r.check_in || !r.check_out || !r.assignment_id || r.ot_reason) return 0;
  const raw = Math.round((Date.parse(r.check_out) - Date.parse(r.check_in)) / 60000);
  const extra = raw - r.paid_minutes - (r.ot_minutes ?? 0);
  return extra > 10 ? extra : 0;
}

/** What still needs a manager on one day: unmarked lates, extra time not decided, missing Ra ca,
 *  absences with neither "Nghỉ có phép" nor "Tự ý bỏ ca", off-schedule punches with no Ra ca. */
export function pendingOf(day: AttendanceDay): PendingItem[] {
  const out: PendingItem[] = [];
  for (const s of day.shifts) {
    const r = s.record;
    const add = (what: string) =>
      out.push({ id: s.assignment_id, date: day.date, name: s.name, what });
    if (!r?.check_in) {
      if (s.ended && !s.leave_reason && !s.no_show?.marked)
        add(`${s.shift_name}: vắng, chưa ghi có phép hay tự ý bỏ ca`);
      continue;
    }
    if (lateCounts(r) && !r.late_status)
      add(`${s.shift_name}: muộn ${r.late_minutes} phút, chưa chọn mức đi muộn`);
    if (r.early && !r.early_status)
      add(
        `${s.shift_name}: về sớm ${r.early_minutes} phút, chưa chọn cho phép / không cho phép${r.early_note ? " (nhân viên đã ghi lý do)" : ""}`,
      );
    if (r.forgot_out) add(`${s.shift_name}: quên Ra ca, chưa tính giờ, cần xác nhận giờ ra`);
    const extra = unapprovedExtra(r);
    if (extra)
      add(
        `${s.shift_name}: làm ngoài giờ ca ${hoursText(extra)}, chưa duyệt tăng ca${r.ot_note ? " (nhân viên đã ghi lý do)" : ""}`,
      );
  }
  for (const r of day.unscheduled) {
    if (r.check_in && !r.check_out)
      out.push({
        id: r.id,
        date: day.date,
        name: r.name ?? "",
        what: "Ngoài lịch: chưa Ra ca, cần sửa giờ ra",
      });
    else if (r.pay_status === "pending")
      out.push({
        id: r.id,
        date: day.date,
        name: r.name ?? "",
        what: `Ngoài lịch: ${hoursText(workedMinutes(r))}, chờ duyệt giờ`,
      });
  }
  return out;
}

/** Owner 2026-12-23 (SQL 59): approved off-schedule punches that earned a meal, so the manager adds the
 *  missing shifts afterwards. Nothing is owed: the item goes away once the shift is on the schedule. */
export function makeUpOf(day: AttendanceDay) {
  return day.unscheduled
    .filter((r) => r.pay_status === "approved" && (r.meals ?? 0) > 0)
    .map((r) => ({ date: day.date, r }));
}

/** Owner 2026-12-22: one month on one table (rows = people, columns = days) instead of opening each day. */
export type MonthCell = {
  date: string;
  minutes: number;
  ot: number;
  shifts: number;
  late: number;
  lateUnexcused: number;
  early: number;
  earlyUnexcused: number;
  absent: number;
  /** Of `absent`: marked "Tự ý bỏ ca" (SQL 84). */
  noShow: number;
  leave: number;
  forgot: number;
  working: number;
  upcoming: number;
  offSchedule: number;
  /** Something a manager still has to decide (same rules as "Cần xử lý"). */
  pending: boolean;
};
export type MonthRow = {
  employee_id: string;
  name: string;
  cells: Record<string, MonthCell>;
  total: MonthCell;
};

const emptyCell = (date: string): MonthCell => ({
  date,
  minutes: 0,
  ot: 0,
  shifts: 0,
  late: 0,
  lateUnexcused: 0,
  early: 0,
  earlyUnexcused: 0,
  absent: 0,
  noShow: 0,
  leave: 0,
  forgot: 0,
  working: 0,
  upcoming: 0,
  offSchedule: 0,
  pending: false,
});
function addRecord(c: MonthCell, r: AttendanceRecord) {
  c.minutes += r.paid_minutes ?? 0;
  c.ot += r.ot_minutes ?? 0;
  if (lateCounts(r)) {
    c.late++;
    if (r.late_status === "unexcused") c.lateUnexcused++;
  }
  // Early leave fields come with SQL 51 (may be missing before it).
  const e = r as { early?: boolean; early_status?: string | null };
  if (e.early) {
    c.early++;
    if (e.early_status === "unexcused") c.earlyUnexcused++;
  }
  if (r.forgot_out) c.forgot++;
  else if (!r.check_out) c.working++;
}

export function monthTable(days: AttendanceDay[]): MonthRow[] {
  const rows = new Map<string, MonthRow>();
  const cell = (id: string, name: string, date: string) => {
    let row = rows.get(id);
    if (!row) {
      row = { employee_id: id, name, cells: {}, total: emptyCell("") };
      rows.set(id, row);
    }
    return (row.cells[date] ??= emptyCell(date));
  };
  for (const day of days) {
    const pending = new Set(pendingOf(day).map((p) => p.name));
    for (const s of day.shifts) {
      const c = cell(s.employee_id, s.name, day.date);
      c.shifts++;
      if (pending.has(s.name)) c.pending = true;
      const r = s.record;
      if (r?.check_in) addRecord(c, r);
      else if (s.leave_reason) c.leave++;
      else if (s.ended) {
        c.absent++;
        if (s.no_show?.marked) c.noShow++;
      } else c.upcoming++;
    }
    for (const r of day.unscheduled) {
      if (!r.check_in) continue;
      const c = cell(r.employee_id, r.name ?? "", day.date);
      c.offSchedule++;
      if (!r.check_out || r.pay_status === "pending") c.pending = true;
      addRecord(c, r);
    }
  }
  const keys: (keyof MonthCell)[] = [
    "minutes",
    "ot",
    "shifts",
    "late",
    "lateUnexcused",
    "early",
    "earlyUnexcused",
    "absent",
    "noShow",
    "leave",
    "forgot",
    "working",
    "upcoming",
    "offSchedule",
  ];
  for (const row of rows.values())
    for (const c of Object.values(row.cells)) {
      for (const k of keys) (row.total[k] as number) += c[k] as number;
      if (c.pending) row.total.pending = true;
    }
  return [...rows.values()].sort((a, b) => a.name.localeCompare(b.name, "vi"));
}
/** "7,5" for 450 minutes: short hours for a table cell. */
export function shortHours(minutes: number) {
  return (Math.round((minutes / 60) * 10) / 10).toString().replace(".", ",");
}
