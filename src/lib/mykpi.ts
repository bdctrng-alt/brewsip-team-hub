import { kpiCoef } from "./bonus";
import type { StoreBonus } from "./bonus-sheet";

/** SQL 46: the signed-in person's own KPI points this month, per store (no money). */
export type MyKpi = {
  store_id: string;
  store_name: string;
  month: string;
  kpi_score: number;
  checklist_score: number | null;
  tasks_done: number;
  tasks_assigned: number;
  violation_points: number;
  violations: { date: string; name: string; points: number; disqualifies?: boolean }[];
  coef: number;
  coef_bands: { min: number; coef: number }[];
  late_count: number;
  eligible: boolean;
  ineligible_reason: string | null;
};
const num = (n: number) => String(Math.round(n * 100) / 100).replace(".", ",");
/** One person's score in the staff list (Nhân sự): points only, no money. */
export type StaffScore = { score: number; coef: number; has_checklist: boolean };
export const scoreKey = (store: string, employee: string) => `${store}:${employee}`;
/**
 * Scores by store + person from Bảng thưởng tháng. Only stores the caller fully sees have people here.
 * The coefficient comes from the score itself: the sheet's own one stays 0 until hours are entered.
 */
export function staffScores(stores: StoreBonus[]) {
  const out: Record<string, StaffScore> = {};
  for (const s of stores) {
    if (s.view !== "full") continue;
    const people = s.live?.people ?? s.sheet?.lines ?? [];
    const bands = (s.live?.settings ?? s.sheet?.settings)?.coef_bands;
    for (const p of people)
      out[scoreKey(s.store_id, p.employee_id)] = {
        score: Number(p.kpi_score),
        coef: kpiCoef(Number(p.kpi_score), bands),
        has_checklist: p.checklist_score !== null,
      };
  }
  return out;
}
/** "≥95 điểm: hệ số 1 · 90–94: 0,95 · … · dưới 60: 0" */
export function bandsText(bands: { min: number; coef: number }[]) {
  const b = [...bands].sort((x, y) => y.min - x.min);
  const parts = b.map((x, i) =>
    i === 0
      ? `từ ${num(x.min)} điểm: hệ số ${num(x.coef)}`
      : `${num(x.min)}–${num(b[i - 1]!.min - 1)}: ${num(x.coef)}`,
  );
  if (b.length) parts.push(`dưới ${num(b[b.length - 1]!.min)}: 0`);
  return parts.join(" · ");
}
/** Green when the bonus coefficient is full, amber when reduced, red when it is 0. */
export function scoreTone(k: Pick<MyKpi, "coef">) {
  return k.coef >= 1 ? "good" : k.coef > 0 ? "warn" : "bad";
}
export { num as kpiNum };
