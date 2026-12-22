import { useState } from "react";
import { useQueries } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { getAttendanceDay } from "@/lib/attendance.functions";
import { monthTable, shortHours, type MonthCell } from "@/lib/attendance";
import { addDays } from "@/lib/schedule";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";

const WD = ["CN", "T2", "T3", "T4", "T5", "T6", "T7"];
const weekday = (d: string) => new Date(`${d}T12:00:00Z`).getUTCDay();

function monthDays(month: string) {
  const out: string[] = [];
  for (let d = `${month}-01`; d.startsWith(month); d = addDays(d, 1)) out.push(d);
  return out;
}
function shiftMonth(month: string, n: number) {
  const [y, m] = month.split("-").map(Number);
  const t = new Date(Date.UTC(y ?? 2026, (m ?? 1) - 1 + n, 1));
  return `${t.getUTCFullYear()}-${String(t.getUTCMonth() + 1).padStart(2, "0")}`;
}

function cellText(c: MonthCell) {
  const worked = c.minutes > 0 || c.working > 0 || c.forgot > 0;
  if (!worked) {
    if (c.absent) return "V";
    if (c.leave) return "P";
    if (c.upcoming) return "·";
    return "";
  }
  let t = c.working && !c.minutes ? "đang" : shortHours(c.minutes);
  if (c.late) t += "M";
  if (c.early) t += "S";
  if (c.forgot) t += "Q";
  if (c.offSchedule) t += "*";
  return t;
}
function cellTone(c: MonthCell) {
  if (c.absent || c.lateUnexcused || c.earlyUnexcused) return "bg-red-100 text-red-900";
  if (c.pending) return "bg-amber-100 text-amber-900";
  if (c.leave && !c.minutes) return "bg-violet-100 text-violet-900";
  if (c.upcoming && !c.minutes) return "text-muted-foreground";
  if (c.late || c.early || c.forgot) return "bg-amber-50 text-amber-900";
  return "bg-green-50 text-green-900";
}
function cellTitle(c: MonthCell) {
  const p: string[] = [];
  if (c.minutes) p.push(`Tính công ${shortHours(c.minutes)} giờ`);
  if (c.ot) p.push(`tăng ca ${shortHours(c.ot)} giờ`);
  if (c.late) p.push(`đi muộn${c.lateUnexcused ? " (không phép)" : ""}`);
  if (c.early) p.push(`về sớm${c.earlyUnexcused ? " (không cho phép)" : ""}`);
  if (c.forgot) p.push("quên Ra ca");
  if (c.working) p.push("đang làm");
  if (c.absent) p.push("vắng");
  if (c.leave) p.push("nghỉ có phép");
  if (c.upcoming) p.push("ca chưa tới");
  if (c.offSchedule) p.push("ngoài lịch");
  if (c.pending) p.push("còn việc cần xử lý");
  return p.join(" · ") + " · bấm để xem ngày này";
}

/** Owner 2026-12-22: the whole month on one table; a cell opens that day below. */
export function AttendanceMonth({
  store,
  today,
  onPick,
}: {
  store: string;
  today: string;
  onPick: (date: string) => void;
}) {
  const [month, setMonth] = useState(today.slice(0, 7));
  const days = monthDays(month);
  const fetchDay = useServerFn(getAttendanceDay);
  const qs = useQueries({
    queries: days.map((date) => ({
      queryKey: ["v1-attendance-day", store, date],
      queryFn: () => fetchDay({ data: { store, date } }),
      retry: false,
      staleTime: 60_000,
    })),
  });
  const loading = qs.some((q) => q.isLoading);
  const error = qs.find((q) => q.error)?.error;
  const rows = monthTable(qs.flatMap((q) => (q.data ? [q.data] : [])));
  return (
    <section className="space-y-3">
      <div className="flex flex-wrap items-end gap-2">
        <Button variant="outline" size="sm" onClick={() => setMonth(shiftMonth(month, -1))}>
          Tháng trước
        </Button>
        <div>
          <Label htmlFor="att-month">Tháng</Label>
          <Input
            id="att-month"
            type="month"
            value={month}
            onChange={(e) => /^\d{4}-\d{2}$/.test(e.target.value) && setMonth(e.target.value)}
          />
        </div>
        <Button variant="outline" size="sm" onClick={() => setMonth(shiftMonth(month, 1))}>
          Tháng sau
        </Button>
        <Button
          variant={month === today.slice(0, 7) ? "default" : "outline"}
          size="sm"
          onClick={() => setMonth(today.slice(0, 7))}
        >
          Tháng này
        </Button>
      </div>
      <p className="text-xs text-muted-foreground">
        Mỗi ô = số giờ được tính công trong ngày. <b>M</b> đi muộn · <b>S</b> về sớm · <b>Q</b> quên
        Ra ca · <b>*</b> ngoài lịch · <b>V</b> vắng · <b>P</b> nghỉ có phép · <b>·</b> ca chưa tới.
        Ô đỏ: vắng hoặc bị trừ điểm. Ô vàng đậm: còn việc cần xử lý. Bấm vào ô để xem và xử lý ngày
        đó.
      </p>
      {loading && <p className="text-sm">Đang tải cả tháng…</p>}
      {error && <p role="alert">{error.message}</p>}
      {!loading && rows.length === 0 && (
        <p className="text-sm">Tháng này chưa có lịch hay chấm công.</p>
      )}
      {rows.length > 0 && (
        <div className="overflow-x-auto rounded-xl border bg-card">
          <table className="border-collapse text-xs">
            <thead>
              <tr className="bg-muted/50">
                <th className="sticky left-0 z-10 min-w-32 bg-muted px-2 py-1 text-left">
                  Nhân viên
                </th>
                {days.map((d) => (
                  <th
                    key={d}
                    className={`min-w-9 px-1 py-1 text-center font-medium ${
                      weekday(d) === 0 ? "text-red-700" : ""
                    } ${d === today ? "bg-primary/15" : ""}`}
                  >
                    {Number(d.slice(8))}
                    <div className="font-normal text-muted-foreground">{WD[weekday(d)]}</div>
                  </th>
                ))}
                <th className="px-2 py-1 text-right">Giờ công</th>
                <th className="px-2 py-1 text-right">Tăng ca</th>
                <th className="px-2 py-1 text-right">Muộn</th>
                <th className="px-2 py-1 text-right">Về sớm</th>
                <th className="px-2 py-1 text-right">Vắng</th>
                <th className="px-2 py-1 text-right">Nghỉ phép</th>
                <th className="px-2 py-1 text-right">Quên Ra</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((row) => (
                <tr key={row.employee_id} className="border-t">
                  <th className="sticky left-0 z-10 bg-card px-2 py-1 text-left font-medium">
                    {row.name}
                  </th>
                  {days.map((d) => {
                    const c = row.cells[d];
                    return (
                      <td key={d} className="p-0.5 text-center">
                        {c && cellText(c) && (
                          <button
                            type="button"
                            title={cellTitle(c)}
                            className={`w-full rounded px-0.5 py-1 font-medium ${cellTone(c)}`}
                            onClick={() => onPick(d)}
                          >
                            {cellText(c)}
                          </button>
                        )}
                      </td>
                    );
                  })}
                  <td className="px-2 py-1 text-right font-semibold">
                    {shortHours(row.total.minutes)}
                  </td>
                  <td className="px-2 py-1 text-right">
                    {row.total.ot ? shortHours(row.total.ot) : ""}
                  </td>
                  <td className="px-2 py-1 text-right">
                    {row.total.late || ""}
                    {row.total.lateUnexcused ? ` (${row.total.lateUnexcused} KP)` : ""}
                  </td>
                  <td className="px-2 py-1 text-right">
                    {row.total.early || ""}
                    {row.total.earlyUnexcused ? ` (${row.total.earlyUnexcused} KP)` : ""}
                  </td>
                  <td className="px-2 py-1 text-right text-red-700">{row.total.absent || ""}</td>
                  <td className="px-2 py-1 text-right">{row.total.leave || ""}</td>
                  <td className="px-2 py-1 text-right">{row.total.forgot || ""}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      <p className="text-xs text-muted-foreground">
        Giờ công và tăng ca tính đến hôm nay, giống Bảng lương. KP = không phép (đã trừ điểm).
      </p>
    </section>
  );
}
