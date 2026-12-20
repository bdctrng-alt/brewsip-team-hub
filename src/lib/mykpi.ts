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
