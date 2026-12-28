import { z } from "zod";

/** One shift of a day (one checklist run) on the "Doanh thu ca" tab (SQL 85). */
export type ShiftRevenueRow = {
  run_id: string;
  shift: string;
  revenue: number | null;
  target: number;
  entered_by_name: string | null;
  entered_at: string | null;
  crew: string[];
};
export type ShiftRevenueDay = {
  date: string;
  locked: boolean;
  shift_bonus: number;
  /** Sum of the shift revenues typed this month (null = none yet). */
  month_total: number | null;
  /** "Doanh thu thực tế" typed on Mục tiêu doanh thu; when set it wins over the sum. */
  month_typed: number | null;
  month_missing: { date: string; shift: string }[];
  shifts: ShiftRevenueRow[];
};
export type MyShiftBonus = {
  store_id: string;
  store_name: string;
  month: string;
  total: number;
  awards: { date: string; shift: string; amount: number }[];
};

export const shiftRevenueDayInput = z.object({
  store: z.uuid(),
  date: z.string().regex(/^\d{4}-\d{2}-\d{2}$/),
});
export const shiftRevenueSaveInput = z.object({
  run: z.uuid(),
  revenue: z.number().int().min(0).max(10_000_000_000).nullable(),
});

/** Đạt / chưa đạt, for the screen. */
export const reached = (r: Pick<ShiftRevenueRow, "revenue" | "target">) =>
  r.revenue !== null && r.revenue >= r.target;

/** "4.200.000" or "4200000" or "4,2tr"-free digits → number; empty → null. */
export function parseMoney(text: string): number | null | "bad" {
  const t = text.replace(/[.\s,đ]/g, "");
  if (!t) return null;
  if (!/^\d{1,11}$/.test(t)) return "bad";
  return Number(t);
}
