import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { getStoreOverview } from "@/lib/overview.functions";
import { overviewTotal, type StoreLine } from "@/lib/overview";
import { localDate } from "@/lib/performance";
import { formatVnd } from "@/lib/raise";
import { useAuth } from "@/components/AuthProvider";
import { LoadError } from "@/components/LoadError";
import { Input } from "@/components/ui/input";

const hours = (n: number) => n.toLocaleString("vi-VN", { maximumFractionDigits: 1 });

function Row({ s, total = false }: { s: StoreLine; total?: boolean }) {
  return (
    <tr className={`border-t ${total ? "font-semibold" : ""}`}>
      <td className="stack-title py-2 pr-3 font-medium">{s.store_name}</td>
      <td data-label="Nhân viên" className="px-2 text-right">
        {s.staff}
      </td>
      <td data-label="Giờ làm" className="px-2 text-right">
        {hours(s.hours)}
      </td>
      <td data-label="Lương tạm tính" className="px-2 text-right">
        {formatVnd(s.pay)}
      </td>
      <td data-label="Chưa nhập lương" className="px-2 text-right">
        <span className={s.no_pay ? "text-amber-700" : ""}>{s.no_pay} người</span>
      </td>
      <td data-label="Đi muộn" className="px-2 text-right">
        {s.late} lần
      </td>
      <td data-label="Vi phạm đã duyệt" className="px-2 text-right">
        {s.violations}
        {s.points > 0 && ` (−${s.points} điểm)`}
      </td>
      <td data-label="Checklist đã xong" className="pl-2 text-right">
        {s.checklists_done}/{s.checklists}
      </td>
    </tr>
  );
}

/** Owner only: every store side by side for one month (SQL 58). */
export function StoreComparison() {
  const { access } = useAuth();
  const now = localDate().slice(0, 7);
  const [month, setMonth] = useState(now);
  const fetch = useServerFn(getStoreOverview);
  const q = useQuery({
    queryKey: ["v1-store-overview", access?.userId, month],
    queryFn: () => fetch({ data: { month } }),
    enabled: !!access?.owner && !!month && month <= now,
    retry: false,
    staleTime: 60_000,
  });
  if (!access?.owner) return null;
  const d = q.data;
  return (
    <section className="mb-5 rounded-xl border bg-card p-5" aria-label="So sánh các cửa hàng">
      <div className="mb-2 flex flex-wrap items-center justify-between gap-2">
        <h2 className="font-semibold">So sánh các cửa hàng</h2>
        <Input
          aria-label="Tháng so sánh"
          type="month"
          className="w-44"
          max={now}
          value={month}
          onChange={(e) => setMonth(e.target.value)}
        />
      </div>
      {q.isLoading && <p className="text-sm text-muted-foreground">Đang tải…</p>}
      {q.error && <LoadError text={q.error.message} onRetry={() => void q.refetch()} />}
      {d && (
        <>
          <div className="overflow-x-auto">
            <table className="stack-table w-full text-sm">
              <thead className="text-xs text-muted-foreground">
                <tr>
                  <th className="py-2 pr-3 text-left font-medium">Cửa hàng</th>
                  <th className="px-2 text-right font-medium">Nhân viên</th>
                  <th className="px-2 text-right font-medium">Giờ làm</th>
                  <th className="px-2 text-right font-medium">Lương tạm tính</th>
                  <th className="px-2 text-right font-medium">Chưa nhập lương</th>
                  <th className="px-2 text-right font-medium">Đi muộn</th>
                  <th className="px-2 text-right font-medium">Vi phạm đã duyệt</th>
                  <th className="pl-2 text-right font-medium">Checklist đã xong</th>
                </tr>
              </thead>
              <tbody>
                {d.stores.map((s) => (
                  <Row key={s.store_id} s={s} />
                ))}
                {d.stores.length > 1 && <Row s={overviewTotal(d.stores)} total />}
              </tbody>
            </table>
          </div>
          <p className="mt-2 text-xs text-muted-foreground">
            Tính đến ngày {d.up_to.split("-").reverse().join("/")}. Lương tạm tính gồm lương cứng
            theo ngày, giờ làm và tăng ca đã duyệt; chưa gồm thưởng và tiền ăn. Lượt chấm công chưa
            duyệt chưa được tính.
          </p>
        </>
      )}
    </section>
  );
}
