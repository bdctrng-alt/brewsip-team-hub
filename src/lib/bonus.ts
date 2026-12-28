// Monthly KPI & bonus formulas (Owner spec 2026-12-17). Pure functions only: the database
// supplies hours, checklist results and violation points; this file turns them into a KPI
// score, a coefficient and money. Every amount is a whole đồng and a fund is never overspent.

export type EmployeeKind = "full_time" | "part_time" | "probation";

/** One band of the KPI → coefficient scale; `min` is the lowest KPI score in the band. */
export type CoefBand = { min: number; coef: number };

/** Owner-editable settings. The defaults are the figures in the Owner's spec. */
export type BonusConfig = {
  performance_fund: number;
  revenue_fund: number;
  revenue_target: number;
  shift_bonus: number;
  /** Revenue a shift must reach for the shift bonus; evening shifts ("tối") have their own. */
  shift_target: number;
  shift_target_evening: number;
  coef_bands: CoefBand[];
  full_time_hours: number;
  part_time_min_hours: number;
  /** Store-wide attendance fund, split like the other funds (hours × attendance coefficient). */
  attendance_fund: number;
  /** Coefficient lost per late arrival (0.1 = −10% per time). */
  attendance_late_step: number;
  /** Any unexcused absence or walked-off shift removes the attendance bonus. */
  attendance_zero_on_absence: boolean;
};

export const DEFAULT_CONFIG: BonusConfig = {
  // Owner 2026-12-28 (SQL 92): from 01/2027 the 1.000.000đ fund is 500.000 hiệu suất + 500.000 chuyên cần.
  performance_fund: 500_000,
  revenue_fund: 2_000_000,
  revenue_target: 300_000_000,
  shift_bonus: 50_000,
  shift_target: 4_000_000,
  shift_target_evening: 2_000_000,
  coef_bands: [
    { min: 105, coef: 1.1 },
    { min: 95, coef: 1 },
    { min: 90, coef: 0.95 },
    // Owner 2026-12-28 (SQL 91), from 01/2027; the server keeps 0,85 / 0,7 / 0,5 for 2026.
    { min: 80, coef: 0.75 },
    { min: 70, coef: 0.55 },
    { min: 60, coef: 0.35 },
  ],
  full_time_hours: 200,
  part_time_min_hours: 100,
  // Chuyên cần: same split as hiệu suất, only from 100 h (part-time) / 200 h (full-time).
  attendance_fund: 500_000,
  attendance_late_step: 0.1,
  attendance_zero_on_absence: true,
};

export type ChecklistTask = {
  weight: number;
  /** done = đạt; failed = không đạt; missed = không làm; exempt = được miễn hợp lệ. */
  result: "done" | "failed" | "missed" | "exempt";
};

/** Điểm checklist = trọng số hoàn thành / trọng số được giao × 100. No tasks → null. */
export function checklistScore(tasks: ChecklistTask[]) {
  let assigned = 0;
  let done = 0;
  for (const t of tasks) {
    if (t.result === "exempt") continue;
    assigned += t.weight;
    if (t.result === "done") done += t.weight;
  }
  if (assigned === 0) return { assigned, done, score: null as number | null };
  return { assigned, done, score: Math.round((done * 10000) / assigned) / 100 };
}

/** Điểm KPI = MAX(0, điểm checklist − điểm vi phạm + điểm chủ động); may go over 100 (Owner 2026-12-24). */
export const kpiScore = (checklist: number, violationPoints: number, initiativePoints = 0) =>
  Math.max(0, Math.round((checklist - violationPoints + initiativePoints) * 100) / 100);

/** Coefficient for a KPI score. It may be above 1; splitFund keeps the total inside the fund. */
export function kpiCoef(score: number, bands: CoefBand[] = DEFAULT_CONFIG.coef_bands) {
  // Bands are whole numbers (95–100, 90–94…): 94.6 is still in the 90–94 band.
  const s = Math.floor(score);
  const band = [...bands].sort((a, b) => b.min - a.min).find((b) => s >= b.min);
  return band ? Math.min(2, Math.max(0, band.coef)) : 0;
}

export type ShareInput = {
  employee_id: string;
  hours: number;
  coef: number;
  /** false = no bonus (thử việc, nghỉ việc, vi phạm loại thưởng…) but hours still count. */
  eligible: boolean;
};

/**
 * Personal share = fund × (personal hours / hours of EVERYONE with valid hours) × coefficient.
 * Each share is rounded to the nearest đồng; if that would pay out more than the fund the
 * excess đồng are taken back from the shares whose rounding went up the most, so the total
 * never exceeds the budget. Unpaid money is kept, never shared out again.
 * Coefficients above 1 are paid from money left over; when that is not enough, every share gets
 * smaller in the same proportion.
 */
export function splitFund(fund: number, rows: ShareInput[]) {
  const totalHours = rows.reduce((s, r) => s + Math.max(0, r.hours), 0);
  const coef = (r: ShareInput) => Math.min(2, Math.max(0, r.coef));
  const wanted = rows.reduce((s, r) => s + (r.eligible ? Math.max(0, r.hours) * coef(r) : 0), 0);
  const base = Math.max(totalHours, wanted);
  const exact = rows.map((r) =>
    totalHours > 0 && r.eligible && r.hours > 0 && fund > 0 ? (fund * r.hours * coef(r)) / base : 0,
  );
  const amounts = exact.map((x) => Math.round(x));
  // Plain rounding per person (what an Excel check gives). Adjust only when the rounded total
  // would exceed the fund, or when the whole fund is owed (everyone eligible at 1,0) and
  // rounding left it a few đồng short.
  const exactTotal = exact.reduce((s, x) => s + x, 0);
  const rounded = amounts.reduce((s, x) => s + x, 0);
  const cap = Math.abs(exactTotal - fund) < 1e-6 ? fund : Math.min(fund, rounded);
  let diff = rounded - cap;
  if (diff !== 0) {
    // Positive diff: take 1đ back from those rounded up the most. Negative: give 1đ to those
    // rounded down the most (only ever up to the exact total, which is ≤ the fund).
    const order = exact
      .map((x, i) => ({ i, x, d: (amounts[i] ?? 0) - x }))
      .filter((o) => o.x > 0)
      .sort((a, b) => (diff > 0 ? b.d - a.d : a.d - b.d));
    for (const o of order) {
      if (diff === 0) break;
      amounts[o.i] = (amounts[o.i] ?? 0) - Math.sign(diff);
      diff -= Math.sign(diff);
    }
  }
  const paid = amounts.reduce((s, x) => s + x, 0);
  return {
    total_hours: totalHours,
    shares: rows.map((r, i) => ({
      employee_id: r.employee_id,
      amount: amounts[i] ?? 0,
      exact: exact[i] ?? 0,
    })),
    paid,
    kept: fund - paid,
  };
}

export type AttendanceInput = {
  kind: EmployeeKind;
  hours: number;
  late_count: number;
  unexcused_absences: number;
  abandoned_shifts: number;
};

/**
 * Thưởng chuyên cần: an independent condition; hours alone are never enough. Returns the
 * attendance coefficient used to split the store's attendance fund (via splitFund).
 */
export function attendance(a: AttendanceInput, cfg: BonusConfig = DEFAULT_CONFIG) {
  if (a.kind === "probation") return { eligible: false, coef: 0, reason: "Thử việc" };
  const need = a.kind === "full_time" ? cfg.full_time_hours : cfg.part_time_min_hours;
  if (a.hours < need) return { eligible: false, coef: 0, reason: `Chưa đủ ${need} giờ` };
  if (cfg.attendance_zero_on_absence && (a.unexcused_absences > 0 || a.abandoned_shifts > 0))
    return { eligible: false, coef: 0, reason: "Nghỉ không phép / bỏ ca" };
  const coef = Math.max(0, Math.round((1 - a.late_count * cfg.attendance_late_step) * 100) / 100);
  if (coef === 0) return { eligible: false, coef, reason: "Đi muộn nhiều lần" };
  return { eligible: true, coef, reason: null as string | null };
}

export const isEveningShift = (shift: string) => /tối/i.test(shift);

export type ShiftPerson = {
  employee_id: string;
  /** All tasks this person was responsible for in the shift (own + shared) were done. */
  checklist_done: boolean;
  /** An approved violation linked to this shift. */
  violated: boolean;
  eligible: boolean;
};

/** Thưởng doanh thu ca: judged per person, so one person's fault never costs the others. */
export function shiftBonus(
  shift: string,
  revenue: number | null,
  people: ShiftPerson[],
  cfg: BonusConfig = DEFAULT_CONFIG,
) {
  const target = isEveningShift(shift) ? cfg.shift_target_evening : cfg.shift_target;
  const reached = revenue !== null && revenue >= target;
  return {
    target,
    reached,
    awards: people.map((p) => {
      const reason = !reached
        ? "Ca chưa đạt doanh thu"
        : !p.eligible
          ? "Không thuộc diện xét thưởng"
          : !p.checklist_done
            ? "Chưa hoàn thành checklist được giao"
            : p.violated
              ? "Có vi phạm trong ca"
              : null;
      return { employee_id: p.employee_id, amount: reason ? 0 : cfg.shift_bonus, reason };
    }),
  };
}
