import { addDays, isoWeekday } from "./schedule";

/** Quick choices for a list by day (Owner 2026-12-29: hôm nay, tuần này, tháng trước). */
export const PERIODS = {
  today: "Hôm nay",
  week: "Tuần này",
  month: "Tháng này",
  last_month: "Tháng trước",
} as const;
export type Period = keyof typeof PERIODS;
export type Range = { from: string; to: string };

const monthOf = (d: string): Range => {
  const first = `${d.slice(0, 7)}-01`;
  const next = addDays(first, 31).slice(0, 7);
  return { from: first, to: addDays(`${next}-01`, -1) };
};
export function periodRange(p: Period, today: string): Range {
  if (p === "today") return { from: today, to: today };
  if (p === "week") {
    const from = addDays(today, 1 - isoWeekday(today));
    return { from, to: addDays(from, 6) };
  }
  return monthOf(p === "month" ? today : addDays(`${today.slice(0, 7)}-01`, -1));
}
/** Which quick choice these days are, if any. */
export const periodOf = (r: Range, today: string) =>
  (Object.keys(PERIODS) as Period[]).find((p) => {
    const x = periodRange(p, today);
    return x.from === r.from && x.to === r.to;
  });

/** "2027-01" and -1 → "2026-12". */
export function shiftMonth(month: string, n: number) {
  const [y, m] = month.split("-").map(Number);
  const t = new Date(Date.UTC(y ?? 2026, (m ?? 1) - 1 + n, 1));
  return `${t.getUTCFullYear()}-${String(t.getUTCMonth() + 1).padStart(2, "0")}`;
}
/** Newest first: 3 months ahead of now (or up to max) back to 18 months ago, always with the picked one. */
export function monthChoices(value: string, now: string, max?: string) {
  const list = Array.from({ length: 22 }, (_, i) => shiftMonth(now, 3 - i));
  return [...new Set([...list, value])]
    .filter((m) => !max || m <= max || m === value)
    .sort()
    .reverse();
}
