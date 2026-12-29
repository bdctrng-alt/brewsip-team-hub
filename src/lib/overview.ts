import { z } from "zod";
import type { StoreBonus } from "./bonus-sheet";
import { summarize, type ShiftRevenueRangeRow } from "./shift-revenue";
export const overviewInput = z.object({ month: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/) });
/** SQL 58: one store in one month, up to today. Pay excludes bonus, meals and advances. */
export type StoreLine = {
  store_id: string;
  store_name: string;
  staff: number;
  no_pay: number;
  hours: number;
  pay: number;
  late: number;
  violations: number;
  points: number;
  checklists: number;
  checklists_done: number;
};
/** Revenue, shifts that reached their target and bonus of the month, from Bảng thưởng tháng and Doanh thu ca. */
export type StoreMoney = {
  /** null = nobody typed any revenue yet. */
  revenue: number | null;
  /** Set only when the revenue counts against a monthly target. */
  target: number | null;
  shifts_typed: number;
  shifts_reached: number;
  shift_bonus: number;
  revenue_bonus: number;
  /** On the total: a store has no revenue yet. */
  partial?: boolean;
};
/** money: null = could not be read; the rest of the table still shows. */
export type OverviewLine = StoreLine & { money: StoreMoney | null };
export type StoreOverview = { month: string; up_to: string; stores: OverviewLine[] };

const SUM = [
  "staff",
  "no_pay",
  "hours",
  "pay",
  "late",
  "violations",
  "points",
  "checklists",
  "checklists_done",
] as const;
export function overviewTotal(stores: StoreLine[]): StoreLine {
  const total = { store_id: "", store_name: "Tất cả cửa hàng" } as StoreLine;
  for (const k of SUM) total[k] = stores.reduce((n, s) => n + s[k], 0);
  return total;
}

/** Same figures as Bảng thưởng tháng: the saved sheet once there is one, the running calculation before. */
export function moneyOf(
  bonus: Pick<StoreBonus, "sheet" | "live">,
  shifts: ShiftRevenueRangeRow[],
): StoreMoney {
  const sums = summarize(shifts, "all");
  const b = bonus.live ?? bonus.sheet;
  return {
    revenue: b?.revenue_actual ?? (sums.typed ? sums.total : null),
    target: bonus.live?.revenue_target ?? null,
    shifts_typed: sums.typed,
    shifts_reached: sums.reached,
    shift_bonus: b?.shift_paid ?? 0,
    revenue_bonus: b?.revenue_paid ?? 0,
  };
}
/** "185 tr", "4,8 tr" from one million on; "350.000" below: short enough to compare on a phone. */
export const shortMoney = (n: number) =>
  Math.abs(n) >= 1_000_000
    ? `${(n / 1_000_000).toLocaleString("vi-VN", { maximumFractionDigits: 1 })} tr`
    : Math.round(n).toLocaleString("vi-VN");
export function moneyTotal(stores: OverviewLine[]): StoreMoney | null {
  const all = stores.flatMap((s) => (s.money ? [s.money] : []));
  if (all.length < stores.length) return null;
  const sum = (f: (m: StoreMoney) => number) => all.reduce((n, m) => n + f(m), 0);
  return {
    revenue: all.some((m) => m.revenue !== null) ? sum((m) => m.revenue ?? 0) : null,
    target: null,
    partial: all.some((m) => m.revenue === null),
    shifts_typed: sum((m) => m.shifts_typed),
    shifts_reached: sum((m) => m.shifts_reached),
    shift_bonus: sum((m) => m.shift_bonus),
    revenue_bonus: sum((m) => m.revenue_bonus),
  };
}

/** Positions that run the store and are not counted as its staff (Owner 2026-12-29). */
export const NOT_STAFF = ["Partner", "Operating Partner"];

export type NoPayPerson = { id: string; full_name: string; store_id: string };
type Staff = NoPayPerson & { user_id: string | null; position: string | null };
type Pay = { employee_id: string; base_salary: number | null; hourly_rate: number | null };
/** Working staff without any salary. Partner and above are not paid from the app, with or without an account. */
export function withoutPay(
  staff: Staff[],
  pay: Pay[],
  roles: { user_id: string; store_id: string; role: string }[],
): NoPayPerson[] {
  const paid = new Set(
    pay
      .filter((p) => Number(p.base_salary) > 0 || Number(p.hourly_rate) > 0)
      .map((p) => p.employee_id),
  );
  const above = new Set(
    roles
      .filter((r) => r.role === "partner" || r.role === "operating_partner")
      .map((r) => `${r.user_id}-${r.store_id}`),
  );
  return staff
    .filter(
      (e) =>
        !paid.has(e.id) &&
        !above.has(`${e.user_id}-${e.store_id}`) &&
        !NOT_STAFF.includes(e.position ?? ""),
    )
    .map(({ id, full_name, store_id }) => ({ id, full_name, store_id }));
}
