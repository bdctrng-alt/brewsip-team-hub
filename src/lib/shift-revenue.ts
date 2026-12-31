import { z } from "zod";

/** The three parts of a day on the "Doanh thu ca" tab (SQL 96), in order. */
export const SLOTS = ["morning", "afternoon", "evening"] as const;
export type Slot = (typeof SLOTS)[number];
export const SLOT_LABEL: Record<Slot, string> = {
  morning: "Ca sáng",
  afternoon: "Ca chiều",
  evening: "Ca tối",
};

export type RevenueStatus = "pending" | "approved";
/** One part of a day (Sáng / Chiều / Tối), whatever checklists exist. */
export type ShiftRevenueRow = {
  slot: Slot;
  shift: string;
  from: string | null;
  to: string | null;
  revenue: number | null;
  /** SQL 96b: a Trưởng ca's figure waits for Quản lý trở lên; only approved ones count. */
  status: RevenueStatus | null;
  target: number;
  entered_by_name: string | null;
  entered_at: string | null;
  /** Set only when someone else approved it. */
  approved_by_name?: string | null;
  /** People below Quản lý with paid minutes in that part (chấm công, else the schedule). */
  crew: { name: string; minutes: number }[];
};
export type ShiftRevenueDay = {
  date: string;
  today: string;
  locked: boolean;
  future: boolean;
  shift_bonus: number;
  /** SQL 96b: Quản lý trở lên approve figures. */
  can_approve: boolean;
  /** Every figure of this store still waiting, oldest first. */
  pending: {
    date: string;
    slot: Slot;
    shift: string;
    revenue: number;
    entered_by_name: string | null;
  }[];
  /** Sum of the approved shift revenues this month (null = none yet). */
  month_total: number | null;
  /** "Doanh thu thực tế" typed on Mục tiêu doanh thu. */
  month_typed: number | null;
  /** From 01/2027 the shift sum is the month's revenue; before, the typed figure wins. */
  month_uses_shifts: boolean;
  month_missing: { date: string; slot: Slot; shift: string }[];
  shifts: ShiftRevenueRow[];
};
export type ShiftRevenueRangeRow = {
  date: string;
  slot: Slot;
  shift: string;
  revenue: number | null;
  status: RevenueStatus | null;
  target: number;
};
export type ShiftRevenueRange = { from: string; to: string; rows: ShiftRevenueRangeRow[] };
export type MyShiftBonus = {
  store_id: string;
  store_name: string;
  month: string;
  total: number;
  awards: { date: string; shift: string; amount: number }[];
};

/** SQL 112: a part of the day whose revenue the signed-in person is asked for. */
export type RevenueDue = {
  store_id: string;
  store_name: string;
  date: string;
  slot: Slot;
  from: string;
  to: string;
};
/** saved = false: somebody else typed it first; nothing was changed. */
export type RevenueSaved = { saved: boolean; revenue: number; by?: string | null };
/** What is typed at Ra ca, per part; skip = "chưa xem được số". */
export type RevenueDraft = Partial<Record<Slot, { text: string; skip?: boolean }>>;
export const draftMissing = (v: RevenueDraft[Slot]) => {
  if (v?.skip) return false;
  const n = parseMoney(v?.text ?? "");
  return n === null || n === "bad" || n <= 0;
};

const day = z.string().regex(/^\d{4}-\d{2}-\d{2}$/);
export const shiftRevenueDayInput = z.object({ store: z.uuid(), date: day });
export const shiftRevenueSaveInput = z.object({
  store: z.uuid(),
  date: day,
  slot: z.enum(SLOTS),
  revenue: z.number().int().min(0).max(10_000_000_000).nullable(),
});
export const myRevenueSaveInput = z.object({
  store: z.uuid(),
  date: day,
  slot: z.enum(SLOTS),
  revenue: z.number().int().min(1).max(10_000_000_000),
});
export const approveManyInput = z.object({
  store: z.uuid(),
  rows: z
    .array(z.object({ date: day, slot: z.enum(SLOTS), revenue: z.number().int().min(0) }))
    .min(1)
    .max(300),
});
export const shiftRevenueRangeInput = z.object({ store: z.uuid(), from: day, to: day });

/** Đạt / chưa đạt, for the screen. */
export const reached = (r: Pick<ShiftRevenueRow, "revenue" | "target">) =>
  r.revenue !== null && r.revenue >= r.target;

/** "4.200.000" or "4200000" → number; empty → null. */
export function parseMoney(text: string): number | null | "bad" {
  const t = text.replace(/[.\s,đ]/g, "");
  if (!t) return null;
  if (!/^\d{1,11}$/.test(t)) return "bad";
  return Number(t);
}

/** "2026-12-28" + n days (calendar days, no time zone involved). */
export function addDays(date: string, n: number): string {
  const [y = 0, m = 1, d = 1] = date.split("-").map(Number);
  const t = new Date(Date.UTC(y, m - 1, d + n));
  return t.toISOString().slice(0, 10);
}

export type Period = "this-week" | "last-week" | "this-month" | "last-month";
export const PERIOD_LABEL: Record<Period, string> = {
  "this-week": "Tuần này",
  "last-week": "Tuần trước",
  "this-month": "Tháng này",
  "last-month": "Tháng trước",
};

/** Monday–Sunday weeks; whole months. "This" periods stop at today. */
export function periodRange(period: Period, today: string): { from: string; to: string } {
  const [y = 0, m = 1, d = 1] = today.split("-").map(Number);
  const dow = (new Date(Date.UTC(y, m - 1, d)).getUTCDay() + 6) % 7; // Monday = 0
  const monday = addDays(today, -dow);
  if (period === "this-week") return { from: monday, to: today };
  if (period === "last-week") return { from: addDays(monday, -7), to: addDays(monday, -1) };
  const first = `${today.slice(0, 7)}-01`;
  if (period === "this-month") return { from: first, to: today };
  const lastEnd = addDays(first, -1);
  return { from: `${lastEnd.slice(0, 7)}-01`, to: lastEnd };
}

/** Totals for one part of the day (or all of them) over a period. */
export function summarize(rows: ShiftRevenueRangeRow[], slot: Slot | "all") {
  const pick = rows.filter((r) => slot === "all" || r.slot === slot);
  const entered = pick.filter((r) => r.revenue !== null);
  // SQL 96b: only approved figures are added up; waiting ones are counted apart.
  const typed = entered.filter((r) => r.status !== "pending");
  const total = typed.reduce((s, r) => s + (r.revenue ?? 0), 0);
  return {
    total,
    typed: typed.length,
    pending: entered.length - typed.length,
    missing: pick.length - entered.length,
    reached: typed.filter((r) => (r.revenue ?? 0) >= r.target).length,
    average: typed.length ? Math.round(total / typed.length) : null,
  };
}
