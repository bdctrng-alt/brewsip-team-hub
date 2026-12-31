import { z } from "zod";

// Đăng ký ca & xếp lịch làm (Owner spec 2026-12-17, SQL 16). The database checks every rule
// (store access, Friday 23:59 deadline, no overlapping shifts); these are its shapes plus
// client-safe date helpers. Weeks always start on Monday, dates are Hà Nội calendar dates.

export type ShiftType = {
  id: string;
  name: string;
  start: string;
  end: string;
  sort: number;
  active: boolean;
};
export type SchedPerson = {
  id: string;
  name: string;
  code: string | null;
  position: string | null;
};
export type Registration = { employee_id: string; date: string; shift_type_id: string };
export type Assignment = Registration & {
  id: string;
  shift_name: string;
  start: string;
  end: string;
  /** Outside the hours the person registered (SQL 16b): they are told and confirm "Đã xem". */
  extra: boolean;
  seen: boolean;
  /** SQL 43: set when the person is on approved leave ("Xin nghỉ" or manager "Nghỉ có phép"). */
  leave_reason?: string | null;
};
/** SQL 77: what the Đăng ký ca form needs to find days in a row without a registered shift. */
export type OffContext = {
  employee_id: string;
  /** First day to count; may lie in the week before (Saturday and Sunday off run on into Monday). */
  from: string;
  /** Days of this week registered at another store. */
  elsewhere: string[];
  /** Points lost for registering nothing by the deadline; null when it does not count. */
  miss_points: number | null;
};
export type DayRun = { from: string; to: string };
export type ScheduleWeek = {
  week_start: string;
  deadline: string;
  registration_open: boolean;
  /** Monday of next week (SQL 24): the only week staff may register for. */
  next_week?: string;
  can_manage: boolean;
  my_employee_id: string | null;
  status: "draft" | "published";
  published_at: string | null;
  updated_at: string | null;
  shift_types: ShiftType[];
  employees: SchedPerson[];
  registrations: Registration[];
  assignments: Assignment[];
  /** SQL 77: how many days in a row without a shift bring the notice. */
  off_min?: number;
  off_context?: OffContext[];
};
export type MyShift = {
  id: string;
  extra: boolean;
  seen: boolean;
  date: string;
  store_id: string;
  store_name: string;
  shift_name: string;
  start: string;
  end: string;
  /** SQL 43: approved leave for this shift. */
  leave_reason?: string | null;
};

const isoDate = z.iso.date();
const monday = isoDate.refine((d) => isoWeekday(d) === 1, "Tuần phải bắt đầu từ thứ Hai");
const hhmm = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, "Giờ dạng 07:00");
const cell = z.object({ date: isoDate, shift_type_id: z.uuid() });

export const weekInput = z.object({ store: z.uuid(), week: monday });
export const registrationInput = z.object({
  store: z.uuid(),
  week: monday,
  employee: z.uuid().nullable(),
  items: z.array(cell).max(100),
});
export const scheduleInput = z.object({
  store: z.uuid(),
  week: monday,
  items: z.array(cell.extend({ employee_id: z.uuid() })).max(1000),
  /** updated_at of the week this edit started from; a newer version is never overwritten (SQL 55). */
  expected: z.string().max(64).nullable(),
});
export const publishInput = z.object({ store: z.uuid(), week: monday, publish: z.boolean() });
/** Row order of people in Lịch làm, set by hand per store (SQL 27). */
export const rowOrderInput = z.object({ store: z.uuid(), ids: z.array(z.uuid()).max(500) });
/** Move item i one step up (-1) or down (+1); returns a new array, unchanged at the ends. */
export function moveItem<T>(list: T[], i: number, step: -1 | 1): T[] {
  const j = i + step;
  if (i < 0 || i >= list.length || j < 0 || j >= list.length) return list;
  const n = [...list];
  [n[i], n[j]] = [n[j]!, n[i]!];
  return n;
}
export const shiftTypeInput = z
  .object({
    id: z.uuid().nullable(),
    store: z.uuid(),
    name: z.string().trim().min(1, "Cần tên ca").max(60),
    start: hhmm,
    end: hhmm,
    sort: z.number().int().min(0).max(999),
    active: z.boolean(),
  })
  .refine((v) => v.end > v.start, { message: "Giờ kết thúc phải sau giờ bắt đầu", path: ["end"] });
export const seenInput = z.object({ ids: z.array(z.uuid()).min(1).max(100) });
export const myShiftsInput = z.object({ from: isoDate, to: isoDate });

// ───────── date helpers (pure, timezone-free: work on YYYY-MM-DD strings) ─────────
function parts(d: string) {
  const [y, m, day] = d.split("-").map(Number);
  return new Date(Date.UTC(y!, m! - 1, day!));
}
function fmt(t: Date) {
  return t.toISOString().slice(0, 10);
}
export function addDays(d: string, n: number) {
  const t = parts(d);
  t.setUTCDate(t.getUTCDate() + n);
  return fmt(t);
}
/** 1 = Monday … 7 = Sunday */
export function isoWeekday(d: string) {
  const w = parts(d).getUTCDay();
  return w === 0 ? 7 : w;
}
export function weekStartOf(d: string) {
  return addDays(d, 1 - isoWeekday(d));
}
export function nextWeekOf(d: string) {
  return addDays(weekStartOf(d), 7);
}
/** Thursday and Friday, the last two days to register for next week: staff are reminded. */
export function isRegisterReminderDay(d: string) {
  const w = isoWeekday(d);
  return w === 4 || w === 5;
}
/** The caller can still register for this week at this store and has not picked any shift. */
export function needsRegistration(w: ScheduleWeek) {
  return (
    !!w.my_employee_id &&
    w.registration_open &&
    w.shift_types.some((t) => t.active) &&
    !w.registrations.some((r) => r.employee_id === w.my_employee_id)
  );
}
/** SQL 77: points this person loses by registering nothing for the week. */
export function missPoints(w: ScheduleWeek, employee: string | null) {
  return w.off_context?.find((c) => c.employee_id === employee)?.miss_points ?? 0;
}
export function weekDays(week: string) {
  return Array.from({ length: 7 }, (_, i) => addDays(week, i));
}
/**
 * Owner 2026-12-25: runs of `min` or more days in a row without a registered shift that touch this
 * week.
 */
export function daysOffRuns(week: string, from: string, registered: Set<string>, min: number) {
  const runs: DayRun[] = [];
  const last = addDays(week, 6);
  let start = "";
  for (let d = from; d <= addDays(last, 1); d = addDays(d, 1)) {
    if (d <= last && !registered.has(d)) {
      start ||= d;
      continue;
    }
    if (start && d > week && d >= addDays(start, min))
      runs.push({ from: start, to: addDays(d, -1) });
    start = "";
  }
  return runs;
}
/** "4 ngày liên tiếp (Thứ Năm 31/12 đến Chủ Nhật 03/01)" */
export function runLabel(r: DayRun) {
  const n = Math.round((parts(r.to).getTime() - parts(r.from).getTime()) / 86400000) + 1;
  return `${n} ngày liên tiếp (${dayLabel(r.from)} đến ${dayLabel(r.to)})`;
}
const DOW = ["", "Thứ Hai", "Thứ Ba", "Thứ Tư", "Thứ Năm", "Thứ Sáu", "Thứ Bảy", "Chủ Nhật"];
export function dayLabel(d: string) {
  const [, m, day] = d.split("-");
  return `${DOW[isoWeekday(d)]} ${day}/${m}`;
}
export function shortDate(d: string) {
  const [, m, day] = d.split("-");
  return `${day}/${m}`;
}
export function weekLabel(week: string) {
  return `${shortDate(week)} – ${shortDate(addDays(week, 6))}`;
}
/** Shift length in hours, e.g. "07:00"–"14:30" = 7.5 */
export function shiftHours(start: string, end: string) {
  const m = (s: string) => Number(s.slice(0, 2)) * 60 + Number(s.slice(3, 5));
  return (m(end) - m(start)) / 60;
}
/** "07:00" → "7h", "14:30" → "14h30" */
export function hourLabel(t: string) {
  return `${Number(t.slice(0, 2))}h${t.slice(3) === "00" ? "" : t.slice(3)}`;
}
export function overlaps(a: { start: string; end: string }, b: { start: string; end: string }) {
  return a.start < b.end && b.start < a.end;
}
export const cellKey = (date: string, shift: string) => `${date}|${shift}`;
export function formatDeadline(iso: string) {
  return new Intl.DateTimeFormat("vi-VN", {
    timeZone: "Asia/Ho_Chi_Minh",
    hour: "2-digit",
    minute: "2-digit",
    weekday: "long",
    day: "2-digit",
    month: "2-digit",
  }).format(new Date(iso));
}
/**
 * Owner 2026-12-17: registering for shifts means "free during those hours". A shift is
 * available for a person when the shifts they registered that day cover its whole time,
 * e.g. Ca Sáng 07–12 + Ca Chiều 12–18 cover Full sáng 07–15.
 */
export function coveredBy(
  shift: { start: string; end: string },
  registered: { start: string; end: string }[],
) {
  let reach = shift.start;
  const sorted = [...registered].sort((a, b) => a.start.localeCompare(b.start));
  for (const r of sorted) {
    if (r.start > reach) break;
    if (r.end > reach) reach = r.end;
    if (reach >= shift.end) return true;
  }
  return reach >= shift.end;
}

// ───────── Xếp lịch grid (Owner 2026-12-18): one colour per shift state ─────────
export type ShiftState =
  | "upcoming" // not started yet
  | "working" // checked in, shift still running
  | "ontime" // checked in ≤10 min late and checked out
  | "late" // checked in more than 10 minutes late
  | "open" // more than 10 minutes past the shift end, no Ra ca
  | "absent" // shift over (or started), no Vào ca, no approved leave
  | "leave"; // nghỉ có phép
export function shiftState(s: {
  started: boolean;
  ended: boolean;
  leave_reason?: string | null;
  record: {
    check_in: string | null;
    check_out: string | null;
    late: boolean;
    forgot_out: boolean;
  } | null;
}): ShiftState {
  const r = s.record;
  if (s.leave_reason && !r?.check_in) return "leave";
  if (!r?.check_in) return s.started ? "absent" : "upcoming";
  if (!r.check_out) return r.forgot_out ? "open" : "working";
  return r.late ? "late" : "ontime";
}
export const SHIFT_STATE_LABEL: Record<ShiftState, string> = {
  upcoming: "Chưa tới ca",
  working: "Đang làm",
  ontime: "Đúng giờ",
  late: "Đi muộn",
  open: "Quên Ra ca",
  absent: "Vắng / chưa Vào ca",
  leave: "Nghỉ có phép",
};
/** "Trang Bùi" → "TB", "Quang" → "QU" */
export function initials(name: string) {
  const w = name.trim().split(/\s+/).filter(Boolean);
  if (w.length === 0) return "?";
  if (w.length === 1) return w[0]!.slice(0, 2).toUpperCase();
  return (w[w.length - 2]![0]! + w[w.length - 1]![0]!).toUpperCase();
}
const SHORT_DOW = ["", "TH 2", "TH 3", "TH 4", "TH 5", "TH 6", "TH 7", "CN"];
export function gridDayLabel(d: string) {
  return `${SHORT_DOW[isoWeekday(d)]} ${shortDate(d)}`;
}

export type Pick = { employee_id: string; date: string; shift_type_id: string };
export const pickKey = (p: Pick) => `${p.employee_id}|${p.date}|${p.shift_type_id}`;
