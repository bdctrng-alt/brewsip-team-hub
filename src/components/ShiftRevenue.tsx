import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { CheckCircle2, CircleDashed } from "lucide-react";
import { getShiftRevenueDay, saveShiftRevenue } from "@/lib/shift-revenue.functions";
import { parseMoney, reached, type ShiftRevenueRow } from "@/lib/shift-revenue";
import { dots, vnd } from "@/lib/revenue";
import { localDate } from "@/lib/performance";
import { can } from "@/lib/access";
import { useAuth } from "@/components/AuthProvider";
import { useStore } from "@/components/StoreContext";
import { LoadError } from "@/components/LoadError";
import { Input } from "@/components/ui/input";
import { Button } from "@/components/ui/button";

/** "Checklist ca tối" → "Ca tối"; sáng, chiều, tối in that order. */
const shiftName = (s: string) => {
  const t = s.replace(/^checklist\s+/i, "");
  return t.charAt(0).toUpperCase() + t.slice(1);
};
const slot = (s: string) => (/tối/i.test(s) ? 3 : /chiều/i.test(s) ? 2 : /sáng/i.test(s) ? 1 : 4);

const dayText = (d: string) => {
  const [y, m, dd] = d.split("-");
  return `${dd}/${m}/${y}`;
};

/**
 * Owner 2026-12-28: no link to FABi, so Quản lý trở lên type each shift's revenue at the end of the day.
 * The app decides if the shift reached its target (shift bonus for the crew, paid with the month's
 * pay from 01/01/2027) and adds the shifts up to the month's revenue.
 */
export function ShiftRevenueTab() {
  const { access } = useAuth();
  const { store } = useStore();
  const [date, setDate] = useState(localDate());
  const allowed = store !== "all" && can(access, "employees.read", store);
  const fetch = useServerFn(getShiftRevenueDay);
  const q = useQuery({
    queryKey: ["v1-shift-revenue", access?.userId, store, date],
    queryFn: () => fetch({ data: { store, date } }),
    enabled: !!access && allowed && /^\d{4}-\d{2}-\d{2}$/.test(date),
    retry: false,
  });
  if (store === "all")
    return <p className="text-muted-foreground">Chọn một cửa hàng để nhập doanh thu ca.</p>;
  if (!allowed)
    return <p className="text-muted-foreground">Chỉ Quản lý trở lên được nhập doanh thu ca.</p>;
  const d = q.data;
  const [y, m] = date.split("-");
  const monthRevenue = d?.month_typed ?? d?.month_total ?? null;
  return (
    <section aria-label="Doanh thu ca" className="space-y-4">
      <p className="text-sm text-muted-foreground">
        Cuối ngày, xem doanh thu từng ca trên FABi rồi nhập vào đây. Ca đạt mục tiêu thì mỗi bạn làm
        ca được cộng 10.000 đ cho mỗi giờ làm trong ca đó, tối đa {vnd(d?.shift_bonus ?? 50000)},
        vào lương cuối tháng (nếu làm xong việc được giao và không có vi phạm hôm đó). Thưởng ca
        tính từ 01/01/2027.
      </p>
      <div className="max-w-xs">
        <Input
          aria-label="Ngày"
          type="date"
          value={date}
          max={localDate()}
          onChange={(e) => setDate(e.target.value)}
        />
      </div>
      {q.isPending && <p role="status">Đang tải…</p>}
      {q.error && <LoadError text={q.error.message} onRetry={() => void q.refetch()} />}
      {d && (
        <>
          {d.locked && (
            <p role="alert" className="rounded-lg border border-amber-300 bg-amber-50 p-3 text-sm">
              Bảng thưởng tháng {Number(m)}/{y} đã gửi duyệt hoặc đã chốt, không sửa doanh thu ca
              được.
            </p>
          )}
          {d.shifts.length === 0 ? (
            <p className="rounded-xl border p-6 text-center text-muted-foreground">
              Ngày {dayText(date)} chưa có ca nào. Ca chỉ hiện khi cửa hàng có checklist cho ca đó.
            </p>
          ) : (
            <div className="grid gap-3 md:grid-cols-3">
              {[...d.shifts]
                .sort((a, b) => slot(a.shift) - slot(b.shift))
                .map((r) => (
                  <ShiftCard key={r.run_id} r={r} locked={d.locked} />
                ))}
            </div>
          )}
          <div className="rounded-xl border bg-card p-4 text-sm">
            <h3 className="mb-1 font-semibold">
              Doanh thu tháng {Number(m)}/{y}
            </h3>
            <p>
              Cộng các ca đã nhập: <b>{vnd(d.month_total)}</b>
            </p>
            {d.month_typed !== null && (
              <p>
                Doanh thu thực tế đã nhập ở tab Mục tiêu doanh thu: <b>{vnd(d.month_typed)}</b>. Số
                này được dùng để xét thưởng doanh thu tháng.
              </p>
            )}
            {d.month_typed === null && (
              <p className="text-muted-foreground">
                Thưởng doanh thu tháng đang xét theo tổng các ca ({vnd(monthRevenue)}). Muốn sửa cho
                khớp FABi thì nhập "Doanh thu thực tế" ở tab Mục tiêu doanh thu.
              </p>
            )}
            {d.month_missing.length > 0 && (
              <p className="mt-2 text-amber-700">
                Còn {d.month_missing.length} ca chưa nhập doanh thu:{" "}
                {d.month_missing
                  .slice(0, 12)
                  .map((x) => `${shiftName(x.shift)} ${dayText(x.date).slice(0, 5)}`)
                  .join(", ")}
                {d.month_missing.length > 12 ? "…" : ""}
              </p>
            )}
          </div>
        </>
      )}
    </section>
  );
}

function ShiftCard({ r, locked }: { r: ShiftRevenueRow; locked: boolean }) {
  const qc = useQueryClient();
  const [text, setText] = useState(r.revenue === null ? "" : dots(String(r.revenue)));
  const save = useServerFn(saveShiftRevenue);
  const value = parseMoney(text);
  const m = useMutation({
    mutationFn: () => save({ data: { run: r.run_id, revenue: value === "bad" ? null : value } }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["v1-shift-revenue"] }),
  });
  const changed = value !== "bad" && value !== r.revenue;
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
        {shiftName(r.shift)}
      </h3>
      <p className="text-sm text-muted-foreground">Mục tiêu: {vnd(r.target)}</p>
      <div className="mt-2 flex gap-2">
        <Input
          aria-label={`Doanh thu ${shiftName(r.shift)}`}
          inputMode="numeric"
          placeholder="Doanh thu ca"
          value={text}
          disabled={locked}
          onChange={(e) => setText(dots(e.target.value))}
        />
        <Button disabled={locked || !changed || m.isPending} onClick={() => m.mutate()}>
          Lưu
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
        </p>
      )}
      <p className="mt-1 text-sm">
        Người làm ca: {r.crew.length ? r.crew.join(", ") : <i>chưa biết ai làm</i>}
      </p>
      {r.entered_by_name && (
        <p className="mt-1 text-xs text-muted-foreground">Nhập bởi {r.entered_by_name}</p>
      )}
    </article>
  );
}
