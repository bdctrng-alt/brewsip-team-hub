import type { ReactNode } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { Link } from "@tanstack/react-router";
import { Gauge } from "lucide-react";
import { getMyKpi } from "@/lib/mykpi.functions";
import { bandsText, kpiNum, scoreTone } from "@/lib/mykpi";
import { localDate } from "@/lib/performance";
import { useAuth } from "@/components/AuthProvider";
import { LoadError } from "@/components/LoadError";

const TONE = {
  good: "text-green-700",
  warn: "text-amber-600",
  bad: "text-red-600",
} as const;

/**
 * Owner 2026-12-20: staff see their KPI points on Tổng quan so they know how much it matters.
 * Same live numbers as Bảng thưởng tháng (SQL 46); points only, no money.
 * `compact` (staff home) keeps the score and the bonus effect, and folds the working under a tap.
 */
export function MyKpiCard({ compact = false }: { compact?: boolean }) {
  const { access } = useAuth();
  const month = localDate().slice(0, 7);
  const fetch = useServerFn(getMyKpi);
  const q = useQuery({
    queryKey: ["v1-my-kpi", access?.userId, month],
    queryFn: () => fetch({ data: { month } }),
    enabled: !!access,
    retry: false,
  });
  const rows = q.data ?? [];
  if (q.error) return <LoadError text={q.error.message} onRetry={() => void q.refetch()} />;
  if (!rows.length) return null;
  const [y, m] = month.split("-");
  return (
    <section
      className={
        compact ? "mb-4 rounded-xl border bg-card p-4" : "mb-5 rounded-xl border bg-card p-5"
      }
      aria-label="Điểm KPI của bạn"
    >
      <h2 className="mb-3 flex items-center gap-2 font-semibold">
        <Gauge className="size-5" /> Điểm KPI tháng {Number(m)}/{y} của bạn
      </h2>
      <div className="space-y-4">
        {rows.map((k) => (
          <div key={k.store_id} className="space-y-2">
            <div className="flex flex-wrap items-baseline gap-x-3 gap-y-1">
              {k.checklist_score === null ? (
                <span className="text-xl font-semibold text-muted-foreground">Chưa đủ dữ liệu</span>
              ) : (
                <>
                  <span className={`text-4xl font-bold tabular-nums ${TONE[scoreTone(k)]}`}>
                    {kpiNum(k.kpi_score)}
                  </span>
                  <span className="text-muted-foreground">/ 100 điểm</span>
                </>
              )}
              {rows.length > 1 && (
                <span className="text-sm text-muted-foreground">· {k.store_name}</span>
              )}
            </div>
            {compact && (
              <p className="text-sm">
                {k.coef >= 1
                  ? "Đang được đủ thưởng hiệu suất"
                  : k.coef > 0
                    ? "Thưởng hiệu suất đang bị giảm"
                    : "Đang không có thưởng hiệu suất"}
                {k.checklist_score === null && " (tạm tính)"}
                {k.violation_points > 0 && (
                  <>
                    {" "}
                    · đã bị trừ <b className="text-red-600">{kpiNum(k.violation_points)} điểm</b>
                  </>
                )}
              </p>
            )}
            <Working fold={compact}>
              <ul className="space-y-1 text-sm">
                <li>
                  Checklist:{" "}
                  {k.checklist_score === null
                    ? "tháng này chưa được giao việc nên chưa chấm được điểm"
                    : `${kpiNum(k.checklist_score)}% (${k.tasks_done}/${k.tasks_assigned} việc)`}
                </li>
                <li>
                  Trừ điểm vi phạm:{" "}
                  <b className={k.violation_points ? "text-red-600" : ""}>
                    {k.violation_points ? `−${kpiNum(k.violation_points)}` : "0"}
                  </b>
                  {k.violations.length > 0 && (
                    <span className="text-muted-foreground">
                      {" "}
                      ({k.violations.map((v) => `${v.name} −${kpiNum(v.points)}`).join("; ")})
                    </span>
                  )}
                </li>
                <li>
                  Hệ số thưởng hiệu suất
                  {k.checklist_score === null ? " (tạm tính theo vi phạm)" : ""}:{" "}
                  <b className={TONE[scoreTone(k)]}>{kpiNum(k.coef)}</b>
                  {k.coef >= 1
                    ? " (được đủ thưởng)"
                    : k.coef > 0
                      ? " (thưởng bị giảm)"
                      : " (không có thưởng hiệu suất)"}
                </li>
              </ul>
              <p className="text-xs text-muted-foreground">
                Điểm KPI = điểm checklist − điểm vi phạm. Điểm càng cao thưởng cuối tháng càng
                nhiều: {bandsText(k.coef_bands)}.{" "}
                <Link to="/vi-pham" className="underline underline-offset-2">
                  Xem vi phạm
                </Link>
              </p>
            </Working>
          </div>
        ))}
      </div>
    </section>
  );
}

function Working({ fold, children }: { fold: boolean; children: ReactNode }) {
  if (!fold) return <>{children}</>;
  return (
    <details>
      <summary className="flex min-h-10 cursor-pointer items-center text-sm text-primary underline underline-offset-2">
        Xem cách tính điểm
      </summary>
      <div className="space-y-2 pt-1">{children}</div>
    </details>
  );
}
