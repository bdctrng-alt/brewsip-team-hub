import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { CheckCircle2, ChevronLeft, ChevronRight, CircleDashed } from "lucide-react";
import {
  approveShiftRevenue,
  getShiftRevenueDay,
  getShiftRevenueRange,
  saveShiftRevenue,
} from "@/lib/shift-revenue.functions";
import {
  addDays,
  parseMoney,
  PERIOD_LABEL,
  periodRange,
  reached,
  SLOT_LABEL,
  SLOTS,
  summarize,
  type Period,
  type ShiftRevenueRangeRow,
  type ShiftRevenueRow,
  type Slot,
} from "@/lib/shift-revenue";
import { dots, vnd } from "@/lib/revenue";
import { localDate } from "@/lib/performance";
import { can } from "@/lib/access";
import { useAuth } from "@/components/AuthProvider";
import { useStore } from "@/components/StoreContext";
import { DayNav } from "@/components/StockDayNav";
import { Help } from "@/components/Help";
import { LoadError } from "@/components/LoadError";
import { Input } from "@/components/ui/input";
import { Button } from "@/components/ui/button";

const dayText = (d: string) => {
  const [y, m, dd] = d.split("-");
  return `${dd}/${m}/${y}`;
};
const WEEKDAY = ["CN", "T2", "T3", "T4", "T5", "T6", "T7"];
const weekday = (d: string) => {
  const [y = 0, m = 1, dd = 1] = d.split("-").map(Number);
  return WEEKDAY[new Date(Date.UTC(y, m - 1, dd)).getUTCDay()];
};
const hours = (min: number) => {
  const h = Math.floor(min / 60);
  const m = Math.round(min % 60);
  return m ? `${h}g${String(m).padStart(2, "0")}` : `${h}g`;
};

/**
 * Owner 2026-12-28: no link to FABi, so Trưởng ca trở lên type the revenue of each part of the day
 * (Sáng / Chiều / Tối) at the end of the day, whatever checklists exist. The shifts add up to the
 * month's revenue (from 01/2027 that sum decides the revenue bonus), and a part that reached its
 * target gives its crew the shift bonus.
 */
export function ShiftRevenueTab() {
  const { access } = useAuth();
  const { store } = useStore();
  const today = localDate();
  const [date, setDate] = useState(today);
  const allowed = store !== "all" && can(access, "colleagues.read", store);
  const fetch = useServerFn(getShiftRevenueDay);
  const valid = /^\d{4}-\d{2}-\d{2}$/.test(date);
  const q = useQuery({
    queryKey: ["v1-shift-revenue", access?.userId, store, date],
    queryFn: () => fetch({ data: { store, date } }),
    enabled: !!access && allowed && valid,
    retry: false,
  });
  if (store === "all")
    return <p className="text-muted-foreground">Chọn một cửa hàng để nhập doanh thu ca.</p>;
  if (!allowed)
    return <p className="text-muted-foreground">Chỉ Trưởng ca trở lên được nhập doanh thu ca.</p>;
  const d = q.data;
  const [y, m] = date.split("-");
  return (
    <section aria-label="Doanh thu ca" className="space-y-4">
      <Help title="Nhập thế nào, thưởng ra sao?">
        <ul className="list-disc space-y-1 pl-4">
          <li>Cuối ngày, Trưởng ca xem doanh thu từng ca trên FABi rồi nhập vào đây.</li>
          <li>Quản lý trở lên kiểm tra và duyệt. Chỉ số đã duyệt mới được tính.</li>
          <li>
            Ca đạt mục tiêu thì mỗi bạn làm ca được cộng 10.000 đ cho mỗi giờ làm trong ca đó, tối
            đa {vnd(d?.shift_bonus ?? 50000)}, vào lương cuối tháng (nếu làm xong việc được giao và
            không có vi phạm trong ca).
          </li>
          <li>Thưởng ca tính từ 01/01/2027.</li>
        </ul>
      </Help>
      <DayNav date={date} today={today} onDate={setDate} />
      {q.isPending && valid && <p role="status">Đang tải…</p>}
      {q.error && <LoadError text={q.error.message} onRetry={() => void q.refetch()} />}
      {d && (
        <>
          {d.can_approve && d.pending.length > 0 && (
            <div
              data-jump="shift_revenue"
              className="rounded-lg border border-amber-300 bg-amber-50 p-3 text-sm"
            >
              <p className="font-medium">Doanh thu ca chờ bạn duyệt ({d.pending.length})</p>
              <ul className="mt-1 flex flex-wrap gap-2">
                {d.pending.slice(0, 20).map((x) => (
                  <li key={`${x.date}-${x.slot}`}>
                    <Button size="sm" variant="outline" onClick={() => setDate(x.date)}>
                      {SLOT_LABEL[x.slot]} {dayText(x.date).slice(0, 5)}: {vnd(x.revenue)}
                      {x.entered_by_name ? ` (${x.entered_by_name})` : ""}
                    </Button>
                  </li>
                ))}
              </ul>
            </div>
          )}
          {d.locked && (
            <p role="alert" className="rounded-lg border border-amber-300 bg-amber-50 p-3 text-sm">
              Bảng thưởng tháng {Number(m)}/{y} đã gửi duyệt hoặc đã chốt, không sửa doanh thu ca
              được.
            </p>
          )}
          <div className="grid gap-3 md:grid-cols-3">
            {d.shifts.map((r) => (
              <ShiftCard
                key={`${store}-${date}-${r.slot}-${r.revenue ?? ""}`}
                r={r}
                store={store}
                date={date}
                locked={d.locked || d.future}
                canApprove={d.can_approve}
              />
            ))}
          </div>
          <div className="rounded-xl border bg-card p-4 text-sm">
            <h3 className="mb-1 font-semibold">
              Doanh thu tháng {Number(m)}/{y}
              {date.slice(0, 7) === today.slice(0, 7) ? " (đến hôm nay)" : ""}
            </h3>
            <p>
              Cộng các ca đã duyệt: <b>{vnd(d.month_total)}</b>
            </p>
            {d.month_uses_shifts ? (
              <p className="text-muted-foreground">
                Số này chính là doanh thu tháng, dùng để xét thưởng doanh thu tháng.
              </p>
            ) : d.month_typed !== null ? (
              <p>
                Doanh thu thực tế đã nhập ở tab Mục tiêu doanh thu: <b>{vnd(d.month_typed)}</b>.
                Tháng này xét thưởng doanh thu theo số đó.
              </p>
            ) : (
              <p className="text-muted-foreground">
                Thưởng doanh thu tháng đang xét theo tổng các ca.
              </p>
            )}
            {d.month_uses_shifts && d.month_missing.length > 0 && (
              <p className="mt-2 text-amber-700">
                Còn {d.month_missing.length} ca chưa nhập doanh thu:{" "}
                {d.month_missing
                  .slice(0, 12)
                  .map((x) => `${SLOT_LABEL[x.slot]} ${dayText(x.date).slice(0, 5)}`)
                  .join(", ")}
                {d.month_missing.length > 12 ? "…" : ""}
              </p>
            )}
          </div>
        </>
      )}
      <RevenueSummary store={store} today={today} onPick={setDate} />
    </section>
  );
}

function ShiftCard({
  r,
  store,
  date,
  locked,
  canApprove,
}: {
  r: ShiftRevenueRow;
  store: string;
  date: string;
  locked: boolean;
  canApprove: boolean;
}) {
  const qc = useQueryClient();
  const [text, setText] = useState(r.revenue === null ? "" : dots(String(r.revenue)));
  const save = useServerFn(saveShiftRevenue);
  const approve = useServerFn(approveShiftRevenue);
  const value = parseMoney(text);
  const pending = r.status === "pending";
  // SQL 96b: once approved only Quản lý trở lên may correct it.
  const frozen = locked || (r.status === "approved" && !canApprove);
  const approving = pending && canApprove;
  const m = useMutation({
    mutationFn: () => {
      const data = { store, date, slot: r.slot, revenue: value === "bad" ? null : value };
      return approving ? approve({ data }) : save({ data });
    },
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: ["v1-shift-revenue"] });
      void qc.invalidateQueries({ queryKey: ["v1-shift-revenue-range"] });
    },
  });
  const changed = value !== "bad" && value !== r.revenue;
  const canPress = approving ? value !== "bad" && value !== null : changed;
  const ok = reached(r);
  return (
    <article className="rounded-xl border bg-card p-4">
      <h3 className="flex items-center gap-2 font-semibold">
        {r.revenue === null ? (
          <CircleDashed className="size-5 text-muted-foreground" />
        ) : ok ? (
          <CheckCircle2 className="size-5 text-green-700" />
        ) : (
          <CircleDashed className="size-5 text-amber-600" />
        )}
        {SLOT_LABEL[r.slot]}
        {r.from && r.to && (
          <span className="text-sm font-normal text-muted-foreground">
            {r.from}–{r.to}
          </span>
        )}
      </h3>
      <p className="text-sm text-muted-foreground">Mục tiêu: {vnd(r.target)}</p>
      <div className="mt-2 flex gap-2">
        <Input
          aria-label={`Doanh thu ${SLOT_LABEL[r.slot]}`}
          inputMode="numeric"
          placeholder="Doanh thu ca"
          value={text}
          disabled={frozen}
          onChange={(e) => setText(dots(e.target.value))}
        />
        <Button disabled={frozen || !canPress || m.isPending} onClick={() => m.mutate()}>
          {approving ? "Duyệt" : "Lưu"}
        </Button>
      </div>
      {m.error && (
        <p role="alert" className="mt-1 text-sm text-red-600">
          {m.error.message}
        </p>
      )}
      {r.revenue !== null && (
        <p className={`mt-2 text-sm font-medium ${ok ? "text-green-700" : "text-amber-700"}`}>
          {ok ? "Đạt mục tiêu" : "Chưa đạt mục tiêu"}
          {pending ? (
            <span className="ml-2 rounded bg-amber-100 px-1.5 py-0.5 text-xs text-amber-800">
              Chờ duyệt
            </span>
          ) : (
            <span className="ml-2 rounded bg-green-100 px-1.5 py-0.5 text-xs text-green-800">
              Đã duyệt
            </span>
          )}
        </p>
      )}
      {approving && (
        <p className="mt-1 text-xs text-muted-foreground">Số sai thì sửa lại rồi bấm Duyệt.</p>
      )}
      {pending && !canApprove && (
        <p className="mt-1 text-xs text-muted-foreground">
          Chưa tính thưởng cho đến khi Quản lý duyệt.
        </p>
      )}
      {r.status === "approved" && !canApprove && (
        <p className="mt-1 text-xs text-muted-foreground">
          Đã duyệt. Muốn sửa, nhờ Quản lý sửa giúp.
        </p>
      )}
      <p className="mt-1 text-sm">
        Người làm ca:{" "}
        {r.crew.length ? (
          r.crew.map((c) => `${c.name} (${hours(c.minutes)})`).join(", ")
        ) : (
          <i>chưa có ai chấm công</i>
        )}
      </p>
      {r.entered_by_name && (
        <p className="mt-1 text-xs text-muted-foreground">
          Nhập bởi {r.entered_by_name}
          {r.approved_by_name ? ` · Duyệt bởi ${r.approved_by_name}` : ""}
        </p>
      )}
    </article>
  );
}

/** Week / month view, all parts or one of them (Owner 2026-12-28). */
function RevenueSummary({
  store,
  today,
  onPick,
}: {
  store: string;
  today: string;
  onPick: (d: string) => void;
}) {
  const { access } = useAuth();
  const [period, setPeriod] = useState<Period>("this-month");
  const [slot, setSlot] = useState<Slot | "all">("all");
  const range = periodRange(period, today);
  const fetch = useServerFn(getShiftRevenueRange);
  const q = useQuery({
    queryKey: ["v1-shift-revenue-range", access?.userId, store, range.from, range.to],
    queryFn: () => fetch({ data: { store, ...range } }),
    enabled: !!access,
    retry: false,
  });
  const rows = q.data?.rows ?? [];
  const sum = summarize(rows, slot);
  // Days nobody typed are counted in the line above; a month of dashes hides the figures.
  const all = [...new Set(rows.map((r) => r.date))].reverse();
  const days = all.filter((d) => rows.some((r) => r.date === d && r.revenue !== null));
  const cell = (d: string, s: Slot) => rows.find((r) => r.date === d && r.slot === s);
  const shown: Slot[] = slot === "all" ? [...SLOTS] : [slot];
  return (
    <section aria-label="Doanh thu theo tuần, tháng" className="rounded-xl border bg-card p-4">
      <h3 className="mb-2 font-semibold">Xem doanh thu theo tuần / tháng</h3>
      <div className="mb-2 grid grid-cols-2 gap-2 sm:flex">
        {(Object.keys(PERIOD_LABEL) as Period[]).map((p) => (
          <Button
            key={p}
            className="min-h-11"
            variant={p === period ? "default" : "outline"}
            onClick={() => setPeriod(p)}
          >
            {PERIOD_LABEL[p]}
          </Button>
        ))}
      </div>
      <div className="mb-3 grid grid-cols-4 gap-2 sm:flex">
        {(["all", ...SLOTS] as const).map((s) => (
          <Button
            key={s}
            className="min-h-11 px-2 sm:px-4"
            variant={s === slot ? "default" : "outline"}
            onClick={() => setSlot(s)}
          >
            {s === "all" ? "Cả ngày" : SLOT_LABEL[s]}
          </Button>
        ))}
      </div>
      {q.isPending && <p role="status">Đang tải…</p>}
      {q.error && <LoadError text={q.error.message} onRetry={() => void q.refetch()} />}
      {q.data && (
        <>
          <p className="text-sm">
            {slot === "all" ? "Tổng doanh thu" : `Doanh thu ${SLOT_LABEL[slot].toLowerCase()}`}{" "}
            {dayText(range.from).slice(0, 5)} – {dayText(range.to).slice(0, 5)}:{" "}
            <b className="text-base">{vnd(sum.total)}</b>
          </p>
          <p className="text-sm text-muted-foreground">
            {sum.typed} ca đã nhập · {sum.reached} ca đạt mục tiêu
            {sum.average !== null ? ` · trung bình ${vnd(sum.average)} / ca` : ""}
            {sum.pending ? ` · ${sum.pending} ca chờ duyệt (chưa cộng)` : ""}
            {sum.missing ? ` · ${sum.missing} ca chưa nhập` : ""}
          </p>
          {days.length === 0 && (
            <p className="mt-3 rounded-lg bg-muted p-3 text-sm">Chưa có ngày nào nhập doanh thu.</p>
          )}
          {days.length < all.length && days.length > 0 && (
            <p className="mt-3 text-sm text-muted-foreground">Chỉ hiện các ngày đã nhập.</p>
          )}
          <div className={`mt-3 overflow-x-auto ${days.length ? "" : "hidden"}`}>
            <table className="w-full whitespace-nowrap text-[13px] sm:text-sm">
              <thead>
                <tr className="border-b text-left text-muted-foreground">
                  <th className="py-1 pr-2 font-medium">Ngày</th>
                  {shown.map((s) => (
                    <th key={s} className="py-1 pr-2 text-right font-medium">
                      {SLOT_LABEL[s]}
                    </th>
                  ))}
                  {slot === "all" && <th className="py-1 text-right font-medium">Cả ngày</th>}
                </tr>
              </thead>
              <tbody>
                {days.map((d) => {
                  const cells = shown.map((s) => cell(d, s));
                  const dayTotal = cells.reduce(
                    (t, c) => t + (c?.status === "pending" ? 0 : (c?.revenue ?? 0)),
                    0,
                  );
                  return (
                    <tr key={d} className="border-b last:border-0">
                      <td className="py-1 pr-2">
                        <button
                          type="button"
                          className="min-h-9 text-primary underline-offset-2 hover:underline"
                          onClick={() => onPick(d)}
                        >
                          {weekday(d)} {dayText(d).slice(0, 5)}
                        </button>
                      </td>
                      {cells.map((c, i) => (
                        <td key={shown[i]} className="py-1 pr-2 text-right">
                          <Amount c={c} />
                        </td>
                      ))}
                      {slot === "all" && (
                        <td className="py-1 text-right font-medium">
                          {cells.some((c) => c?.revenue != null && c.status !== "pending")
                            ? bare(dayTotal)
                            : "–"}
                        </td>
                      )}
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </>
      )}
    </section>
  );
}

/** In the table: no "đ" behind every figure, so four columns fit a phone. */
const bare = (n: number) => vnd(n).replace(/\s*đ$/, "");

function Amount({ c }: { c: ShiftRevenueRangeRow | undefined }) {
  if (!c || c.revenue === null) return <span className="text-muted-foreground">–</span>;
  if (c.status === "pending")
    return <span className="text-amber-700">{bare(c.revenue)} (chờ duyệt)</span>;
  const ok = c.revenue >= c.target;
  return <span className={ok ? "text-green-700" : undefined}>{bare(c.revenue)}</span>;
}
