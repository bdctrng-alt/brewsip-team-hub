import type { BonusPerson } from "./bonus-sheet";
import type { TimesheetRow } from "./attendance";

// "Nhập giờ làm": a saved row replaces the QR hours in Bảng lương, so an empty box must never be sent as 0.

export const HOURS_COLS = [
  ["hours", "Giờ làm", 744, false],
  ["ot_hours", "Giờ OT duyệt", 744, false],
  ["late_count", "Số lần muộn", 100, true],
  ["late_minutes", "Số phút muộn", 100000, true],
  ["unexcused_absences", "Nghỉ không phép", 31, true],
  ["abandoned_shifts", "Bỏ ca", 100, true],
  ["approved_leave_days", "Nghỉ phép duyệt (ngày)", 31, false],
] as const;
export type HoursField = (typeof HOURS_COLS)[number][0];
export type HoursRow = Record<HoursField, string> & {
  employee_id: string;
  full_name: string;
  probation: boolean;
  /** A row is already stored for this month. */
  saved: boolean;
  /** The viewer's own row: someone else has to enter it (the Owner is exempt). */
  self: boolean;
  /** Check-ins of this month a manager has not approved yet. */
  pending: number;
  /** Hours from QR check-in, for comparison; null = no shift or check-in this month. */
  qr: number | null;
};

const text = (n: number | null | undefined) => (n ? String(n) : "");

export function hoursRow(p: BonusPerson): HoursRow {
  return {
    employee_id: p.employee_id,
    full_name: p.full_name,
    probation: p.kind === "probation",
    saved: p.has_hours,
    self: false,
    pending: 0,
    qr: null,
    hours: p.has_hours ? String(p.hours) : "",
    ot_hours: text(p.ot_hours),
    late_count: text(p.late_count),
    late_minutes: text(p.late_minutes),
    unexcused_absences: text(p.absences),
    abandoned_shifts: text(p.abandoned),
    approved_leave_days: text(p.leave_days),
  };
}

/** Puts the QR numbers next to each row, and into it when `overwrite` or nothing is stored or typed yet.
 *  People with check-ins still waiting for approval are left alone: their hours are not final. */
export function withQr(rows: HoursRow[], data: TimesheetRow[], overwrite: boolean): HoursRow[] {
  const byId = new Map(data.map((d) => [d.employee_id, d]));
  return rows.map((r) => {
    const d = byId.get(r.employee_id);
    if (!d) return r;
    const self = !!d.self;
    const pending = d.pending ?? d.forgot_out;
    if (!d.records && !d.shifts) return { ...r, self, pending };
    const next = { ...r, self, pending, qr: d.hours };
    const typed = HOURS_COLS.some(([k]) => r[k].trim());
    if (self || pending || (!overwrite && (r.saved || typed))) return next;
    return {
      ...next,
      hours: String(d.hours),
      ot_hours: text(d.ot_hours),
      late_count: text(d.late_count),
      late_minutes: text(d.late_minutes),
      unexcused_absences: text(d.unexcused_absences),
      approved_leave_days: text(d.approved_leave_days),
    };
  });
}

/** Rows to store. A row with every box empty is skipped (Bảng lương keeps the QR hours); a row with
 *  something typed needs its hours, and text that is not a number stops the save instead of becoming 0. */
export function hoursPayload(rows: HoursRow[]) {
  const errors: string[] = [];
  const out = [];
  for (const r of rows) {
    if (r.self) continue;
    if (!r.saved && HOURS_COLS.every(([k]) => !r[k].trim())) continue;
    const v = {} as Record<HoursField, number>;
    for (const [k, label, max, whole] of HOURS_COLS) {
      const raw = r[k].trim().replace(",", ".");
      if (!raw) {
        if (k === "hours")
          errors.push(`${r.full_name}: chưa có giờ làm (không làm giờ nào thì nhập 0)`);
        v[k] = 0;
        continue;
      }
      const n = Number(raw);
      if (!/^\d+(\.\d+)?$/.test(raw) || n > max || (whole && !Number.isInteger(n)))
        errors.push(`${r.full_name}: "${r[k]}" ở ô ${label} không hợp lệ`);
      v[k] = n;
    }
    out.push({ employee_id: r.employee_id, ...v, note: "" });
  }
  return { rows: out, errors };
}
