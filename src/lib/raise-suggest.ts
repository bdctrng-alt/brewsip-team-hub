import { z } from "zod";

// Gợi ý tăng lương (SQL 52): the database picks the level from finished months; the app only shows it
// and pre-fills the form. A person proposes, Owner/Partner decides.
export type LevelKey = "excellent" | "very_good" | "good";
export const LEVEL_LABEL: Record<LevelKey, string> = {
  excellent: "Xuất sắc",
  very_good: "Rất tốt",
  good: "Tốt",
};
export type SuggestMonth = {
  month: string;
  /** false: the running month, shown but never counted. */
  done: boolean;
  /** null: no checklist work that month, so there is no score. */
  kpi: number | null;
  hours: number;
  violations: number;
  /** SQL 88: arrivals more than 10 minutes late (asked ahead or not) and mistakes with customers the person reported. */
  late?: number;
  self_mistakes?: number;
};
export type Suggestion = {
  level: LevelKey | "none";
  /** Finished months the level was judged on. */
  months_used?: number;
  hourly_add?: number;
  base_pct?: number;
  missing: string[];
  /** SQL 84: "Tự ý bỏ ca" twice within 3 months blocks the suggestion until this day. */
  no_show?: { before: string; last: string; until: string };
  months: SuggestMonth[];
  last_raise: string | null;
  /** Hire date or last raise, whichever is later: earlier months don't count. */
  since: string | null;
  pay_kind: "hourly" | "monthly" | "none";
};
const level = z.object({
  key: z.enum(["excellent", "very_good", "good"]),
  months: z.number().int().min(1).max(6),
  avg_min: z.number().min(0).max(100),
  month_min: z.number().min(0).max(100),
  max_violations: z.number().int().min(0).max(100).nullable(),
  /** SQL 88, per month; absent before it. */
  max_late: z.number().int().min(0).max(100).nullish(),
  max_self: z.number().int().min(0).max(100).nullish(),
  hourly_add: z.number().int().min(0).max(100_000),
  base_pct: z.number().min(0).max(50),
});
export const raiseSettingsInput = z.object(
  {
    levels: z.array(level).length(3),
    full_time_hours: z.number().min(0).max(400),
    part_time_hours: z.number().min(0).max(400),
    /** SQL 84: months without a suggestion after a second no-show; absent before it. */
    no_show_months: z.number().int().min(0).max(12).optional(),
    /** SQL 94: least number of months between two raises; absent before it. */
    gap_months: z.number().int().min(0).max(12).optional(),
  },
  "Cài đặt không hợp lệ",
);
export type RaiseSettings = z.infer<typeof raiseSettingsInput>;
export type RaiseSuggestions = { settings: RaiseSettings; people: Record<string, Suggestion> };
export const addInput = z
  .object({
    employee_id: z.uuid(),
    /** Set when sending a returned proposal again. */
    id: z.uuid().nullable(),
    hourly_add: z.number().int().min(1).max(100_000).nullable(),
    base_pct: z.number().positive().max(50).nullable(),
    reason: z.string().trim().min(1, "Cần lý do đề xuất").max(2000),
  })
  .refine((v) => (v.hourly_add === null) !== (v.base_pct === null), "Nhập mức tăng đề xuất");

const round1 = (n: number) => Math.round(n * 10) / 10;
export const num1 = (n: number) => round1(n).toLocaleString("vi-VN");

/** The last `count` finished months since the hire date / last raise, summarised for the page. */
export function summarize(s: Suggestion, count: number) {
  const months = s.months
    .filter((m) => m.done && (!s.since || `${m.month}-01` >= s.since))
    .slice(0, count);
  const scores = months.flatMap((m) => (m.kpi === null ? [] : [Number(m.kpi)]));
  return {
    months: months.length,
    scored: scores.length,
    avg: scores.length ? round1(scores.reduce((a, b) => a + b, 0) / scores.length) : null,
    low: scores.length ? round1(Math.min(...scores)) : null,
    hours: months.length
      ? round1(months.reduce((a, m) => a + Number(m.hours), 0) / months.length)
      : null,
    violations: months.reduce((a, m) => a + m.violations, 0),
    late: months.reduce((a, m) => a + (m.late ?? 0), 0),
  };
}
/** Suggested new pay for someone who may see the current pay. Same rounding as SQL 52. */
export function suggestedPay(s: Suggestion, hourly: number | null, base: number | null) {
  if (s.level === "none") return { hourly: null, base: null };
  if (s.pay_kind === "hourly" && hourly)
    return { hourly: hourly + (s.hourly_add ?? 0), base: null };
  if (s.pay_kind === "monthly" && base)
    return { hourly: null, base: Math.round((base * (1 + (s.base_pct ?? 0) / 100)) / 1000) * 1000 };
  return { hourly: null, base: null };
}
export function addText(s: Suggestion) {
  if (s.level === "none" || s.pay_kind === "none") return "";
  return s.pay_kind === "hourly"
    ? `+${(s.hourly_add ?? 0).toLocaleString("vi-VN")}đ/giờ`
    : `+${num1(s.base_pct ?? 0)}% lương tháng`;
}
/** Draft reason; the proposer edits it before sending. */
export function suggestedReason(s: Suggestion) {
  if (s.level === "none") return "";
  const n = s.months_used ?? 1;
  const r = summarize(s, n);
  return `${LEVEL_LABEL[s.level]}: ${n} tháng gần nhất điểm trung bình ${num1(r.avg ?? 0)}, tháng thấp nhất ${num1(r.low ?? 0)}, trung bình ${num1(r.hours ?? 0)} giờ/tháng, ${r.violations} vi phạm, đi muộn ${r.late} lần.`;
}
