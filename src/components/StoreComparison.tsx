import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { getStoreOverview } from "@/lib/overview.functions";
import {
  moneyTotal,
  overviewTotal,
  shortMoney,
  type OverviewLine,
  type StoreMoney,
} from "@/lib/overview";
import { localDate } from "@/lib/performance";
import { useAuth } from "@/components/AuthProvider";
import { Help } from "@/components/Help";
import { LoadError } from "@/components/LoadError";
import { Input } from "@/components/ui/input";

const hours = (n: number) => n.toLocaleString("vi-VN", { maximumFractionDigits: 1 });

type Line = {
  label: string;
  value: (s: OverviewLine) => string;
  note?: (s: OverviewLine) => string;
  /** Fewer is better: the store with the most is marked. */
  bad?: (s: OverviewLine) => number;
};
/** "—" when the figures of revenue and bonus could not be read. */
const of = (f: (m: StoreMoney) => string) => (s: OverviewLine) => (s.money ? f(s.money) : "—");
// Owner 2026-12-29: revenue, hours, pay, violations, shifts that reached the target and the two bonuses come first.
const LINES: Line[] = [
  {
    label: "Doanh thu",
    value: of((m) => (m.revenue === null ? "Chưa nhập" : shortMoney(m.revenue))),
    note: (s) =>
      s.money?.revenue && s.money.target
        ? `${Math.floor((s.money.revenue / s.money.target) * 100)}% mục tiêu`
        : s.money?.partial && s.money.revenue
          ? "chưa đủ"
          : "",
  },
  { label: "Giờ làm", value: (s) => hours(s.hours) },
  { label: "Lương tạm tính", value: (s) => shortMoney(s.pay) },
  {
    label: "Vi phạm đã duyệt",
    value: (s) => String(s.violations),
    note: (s) => (s.points > 0 ? `−${s.points} điểm` : ""),
    bad: (s) => s.points,
  },
  {
    label: "Ca đạt mục tiêu",
    value: of((m) => (m.shifts_typed ? `${m.shifts_reached}/${m.shifts_typed}` : "Chưa nhập")),
  },
  { label: "Thưởng ca", value: of((m) => shortMoney(m.shift_bonus)) },
  { label: "Thưởng doanh thu tháng", value: of((m) => shortMoney(m.revenue_bonus)) },
  { label: "Đi muộn", value: (s) => String(s.late), bad: (s) => s.late },
  {
    label: "Checklist đã xong",
    value: (s) =>
      s.checklists ? `${Math.round((s.checklists_done / s.checklists) * 100)}%` : "Chưa có",
    note: (s) => (s.checklists ? `${s.checklists_done}/${s.checklists}` : ""),
  },
  { label: "Nhân viên", value: (s) => String(s.staff) },
];

/** Owner 2026-12-29: "So sánh nên dễ nhìn hơn": one line per subject, the stores next to each other, on a phone too. */
function Lines({ stores }: { stores: OverviewLine[] }) {
  const many = stores.length > 1;
  const total = many ? { ...overviewTotal(stores), money: moneyTotal(stores) } : null;
  const cell = "py-2.5 whitespace-nowrap border-l px-1 text-right align-top sm:px-3 tabular-nums";
  return (
    <table className="w-full text-[13px] sm:text-sm">
      <thead>
        <tr>
          <td />
          {stores.map((s) => (
            <th
              key={s.store_id}
              scope="col"
              className="whitespace-nowrap border-l px-1 py-2 text-right font-semibold sm:px-3"
            >
              {s.store_name}
            </th>
          ))}
          {total && (
            <th
              scope="col"
              className="border-l bg-muted/60 px-1 py-2 text-right font-medium text-muted-foreground sm:px-3"
            >
              Tổng
            </th>
          )}
        </tr>
      </thead>
      <tbody>
        {LINES.map((l) => {
          const counts = l.bad && many ? stores.map(l.bad) : [];
          // All the same: nobody stands out.
          const most = new Set(counts).size > 1 ? Math.max(...counts) : 0;
          return (
            <tr key={l.label} className="border-t">
              <th
                scope="row"
                className="py-2.5 pr-1 text-left align-top font-normal text-muted-foreground"
              >
                {l.label}
              </th>
              {stores.map((s) => (
                <td key={s.store_id} className={`${cell} font-semibold`}>
                  <span
                    className={
                      most > 0 && l.bad?.(s) === most
                        ? "rounded bg-amber-100 px-1.5 py-0.5 text-amber-900"
                        : ""
                    }
                  >
                    {l.value(s)}
                  </span>
                  {l.note?.(s) && (
                    <span className="mt-0.5 block text-xs font-normal text-muted-foreground">
                      {l.note(s)}
                    </span>
                  )}
                </td>
              ))}
              {total && (
                <td className={`${cell} bg-muted/60 text-muted-foreground`}>
                  {l.value(total)}
                  {l.note?.(total) && <span className="mt-0.5 block text-xs">{l.note(total)}</span>}
                </td>
              )}
            </tr>
          );
        })}
      </tbody>
    </table>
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
    <section
      className="mb-5 rounded-xl border bg-card p-3 sm:p-5"
      aria-label="So sánh các cửa hàng"
    >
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
            <Lines stores={d.stores} />
          </div>
          <p className="mt-2 text-sm text-muted-foreground">
            Tính đến ngày {d.up_to.split("-").reverse().join("/")}. tr = triệu đồng.
            {d.stores.length > 1 && " Ô màu vàng là cửa hàng nhiều nhất ở mục đó."}
          </p>
          <Help title="Các số này tính thế nào?">
            <p>
              Lương tạm tính gồm lương cứng theo ngày, giờ làm và tăng ca đã duyệt; chưa gồm thưởng
              và tiền ăn. Lượt chấm công chưa duyệt chưa được tính.
            </p>
            <p>
              Ca đạt mục tiêu tính trên các ca đã nhập doanh thu. Tiền thưởng là số tạm tính cho tới
              khi bảng thưởng được duyệt.
            </p>
          </Help>
        </>
      )}
    </section>
  );
}
