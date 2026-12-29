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
/** The months these days touch, as YYYY-MM. */
export function monthsOf(r: Range) {
  const out = [];
  for (let m = monthOf(r.from); m.from <= r.to; m = monthOf(addDays(m.to, 1)))
    out.push(m.from.slice(0, 7));
  return out;
}
