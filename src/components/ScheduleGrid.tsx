import { useMemo, useState } from "react";
import { useQueries } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { Plus, Star, X } from "lucide-react";
import { getAttendanceDay } from "@/lib/attendance.functions";
import type { DayShift } from "@/lib/attendance";
import {
  SHIFT_STATE_LABEL,
  coveredBy,
  gridDayLabel,
  initials,
  isoWeekday,
  overlaps,
  pickKey,
  shiftState,
  type Pick,
  weekDays,
  type ScheduleWeek,
  type ShiftState,
  type ShiftType,
} from "@/lib/schedule";
import { Popover, PopoverContent, PopoverTrigger } from "@/components/ui/popover";

// Xếp lịch as a week grid (Owner 2026-12-18): one row per person, one column per day. Each
// shift is a coloured card with the real Vào ca / Ra ca times; "+" adds a shift, "×" removes one.
// Changes stay local until "Lưu lịch" (the parent keeps the picks).

const STATE_CLASS: Record<ShiftState | "new", string> = {
  upcoming: "border-slate-300 bg-slate-50 text-slate-600",
  working: "border-sky-300 bg-sky-50 text-sky-900",
  ontime: "border-green-300 bg-green-50 text-green-900",
  late: "border-amber-300 bg-amber-50 text-amber-900",
  open: "border-red-300 bg-red-50 text-red-900",
  absent: "border-red-300 bg-red-50 text-red-900",
  leave: "border-violet-300 bg-violet-50 text-violet-900",
  new: "border-dashed border-primary bg-primary/5 text-foreground",
};
const AVATAR = [
  "bg-violet-500",
  "bg-blue-600",
  "bg-cyan-500",
  "bg-amber-500",
  "bg-emerald-600",
  "bg-rose-500",
  "bg-slate-800",
  "bg-indigo-600",
];
function avatarColor(id: string) {
  let h = 0;
  for (const c of id) h = (h * 31 + c.charCodeAt(0)) >>> 0;
  return AVATAR[h % AVATAR.length];
}
const hm = (iso: string | null | undefined) =>
  iso
    ? new Intl.DateTimeFormat("vi-VN", {
        timeZone: "Asia/Ho_Chi_Minh",
        hour: "2-digit",
        minute: "2-digit",
        hour12: false,
      }).format(new Date(iso))
    : "--:--";

export function ScheduleGrid({
  d,
  store,
  today,
  picks,
  onToggle,
}: {
  d: ScheduleWeek;
  store: string;
  today: string;
  picks: Set<string>;
  onToggle: (p: Pick) => void;
}) {
  const days = weekDays(d.week_start);
  const fetchDay = useServerFn(getAttendanceDay);
  // Real check-in/out only exists up to today; future days need no request.
  const att = useQueries({
    queries: days.map((day) => ({
      queryKey: ["v1-attendance-day", store, day],
      queryFn: () => fetchDay({ data: { store, date: day } }),
      enabled: day <= today,
      retry: false,
      staleTime: 60_000,
    })),
  });
  const byAssignment = useMemo(() => {
    const m = new Map<string, DayShift>();
    for (const q of att) for (const s of q.data?.shifts ?? []) m.set(s.assignment_id, s);
    return m;
  }, [att]);
  const saved = useMemo(() => new Map(d.assignments.map((a) => [pickKey(a), a])), [d]);
  const typeById = useMemo(() => new Map(d.shift_types.map((t) => [t.id, t])), [d]);
  const types = useMemo(() => {
    const used = new Set(d.assignments.map((a) => a.shift_type_id));
    return d.shift_types
      .filter((t) => t.active || used.has(t.id))
      .sort((a, b) => a.start.localeCompare(b.start) || a.sort - b.sort);
  }, [d]);
  const regs = useMemo(() => {
    const m = new Map<string, ShiftType[]>();
    for (const r of d.registrations) {
      const t = typeById.get(r.shift_type_id);
      if (!t) continue;
      const k = `${r.employee_id}|${r.date}`;
      m.set(k, [...(m.get(k) ?? []), t]);
    }
    return m;
  }, [d, typeById]);
  const cellPicks = (emp: string, day: string) =>
    types
      .map((t) => ({ employee_id: emp, date: day, shift_type_id: t.id, t }))
      .filter((p) => picks.has(pickKey(p)));

  return (
    <div className="space-y-2">
      <div className="flex flex-wrap gap-2 text-xs">
        {(["upcoming", "working", "ontime", "late", "open", "leave"] as const).map((s) => (
          <span key={s} className={`rounded-md border px-2 py-0.5 ${STATE_CLASS[s]}`}>
            {s === "open" ? "Quên Ra ca / vắng" : SHIFT_STATE_LABEL[s]}
          </span>
        ))}
        <span className={`rounded-md border px-2 py-0.5 ${STATE_CLASS.new}`}>
          Mới xếp, chưa lưu
        </span>
        <span className="px-1 py-0.5 text-muted-foreground">
          “ngoài ĐK” = xếp ngoài giờ người đó đã đăng ký
        </span>
      </div>
      <div className="overflow-x-auto rounded-xl border bg-card">
        <table className="w-full min-w-[980px] table-fixed border-collapse text-sm">
          <thead>
            <tr className="border-b">
              <th className="sticky left-0 z-10 w-44 bg-card px-3 py-3 text-left font-semibold uppercase text-muted-foreground">
                Nhân viên
              </th>
              {days.map((day) => {
                const isToday = day === today;
                const sun = isoWeekday(day) === 7;
                return (
                  <th
                    key={day}
                    className={`px-2 py-3 text-center font-semibold ${isToday ? "text-green-700" : sun ? "text-red-600" : "text-muted-foreground"}`}
                  >
                    {gridDayLabel(day)}
                    {isToday && (
                      <Star className="ml-1 inline size-3.5 fill-current" aria-label="hôm nay" />
                    )}
                  </th>
                );
              })}
            </tr>
          </thead>
          <tbody>
            {d.employees.map((e) => (
              <tr key={e.id} className="border-b last:border-0">
                <th
                  scope="row"
                  className="sticky left-0 z-10 bg-card px-3 py-2 text-left font-medium"
                >
                  <div className="flex items-center gap-2">
                    <span
                      aria-hidden
                      className={`grid size-9 shrink-0 place-items-center rounded-full text-xs font-bold text-white ${avatarColor(e.id)}`}
                    >
                      {initials(e.name)}
                    </span>
                    <span className="leading-tight">
                      {e.name}
                      {e.position && (
                        <span className="block text-xs font-normal text-muted-foreground">
                          {e.position}
                        </span>
                      )}
                    </span>
                  </div>
                </th>
                {days.map((day) => {
                  const ps = cellPicks(e.id, day);
                  const free = regs.get(`${e.id}|${day}`) ?? [];
                  return (
                    <td
                      key={day}
                      className={`p-1.5 align-top ${day === today ? "bg-green-50/40" : ""}`}
                    >
                      <div className="flex min-h-16 flex-col gap-1.5">
                        {ps.map((p) => {
                          const a = saved.get(pickKey(p));
                          const s = a ? byAssignment.get(a.id) : undefined;
                          const st: ShiftState | "new" = !a
                            ? "new"
                            : s
                              ? shiftState(s)
                              : day < today
                                ? "absent"
                                : "upcoming";
                          const clash = ps.some((o) => o.t.id !== p.t.id && overlaps(o.t, p.t));
                          // Saved shifts use the database flag; a new pick is checked against the registered hours.
                          const extra = a ? a.extra : !coveredBy(p.t, free);
                          return (
                            <div
                              key={p.t.id}
                              title={st === "new" ? "Mới xếp, chưa lưu" : SHIFT_STATE_LABEL[st]}
                              className={`group relative rounded-lg border px-2 py-1.5 ${clash ? "border-2 border-red-600" : ""} ${STATE_CLASS[st]}`}
                            >
                              <div className="pr-4 font-medium">{p.t.name}</div>
                              <div className="text-xs tabular-nums">
                                {s?.record?.check_in
                                  ? `${hm(s.record.check_in)} – ${s.record.check_out ? hm(s.record.check_out) : "--:--"}`
                                  : `${p.t.start} – ${p.t.end}`}
                              </div>
                              {(extra || clash) && (
                                <div className="text-[11px]">
                                  {clash ? "trùng giờ" : extra ? "ngoài ĐK" : ""}
                                  {a?.extra && d.status === "published" && !clash
                                    ? a.seen
                                      ? " · đã xem"
                                      : " · chưa xem"
                                    : ""}
                                </div>
                              )}
                              <button
                                type="button"
                                aria-label={`Bỏ ${p.t.name} của ${e.name} ngày ${gridDayLabel(day)}`}
                                className="absolute right-1 top-1 rounded p-0.5 opacity-60 hover:bg-black/10 hover:opacity-100"
                                onClick={() => onToggle(p)}
                              >
                                <X className="size-3.5" />
                              </button>
                            </div>
                          );
                        })}
                        <AddShift
                          label={`Xếp ca cho ${e.name} ngày ${gridDayLabel(day)}`}
                          compact={ps.length > 0}
                          types={types.filter((t) => t.active && !ps.some((p) => p.t.id === t.id))}
                          free={free}
                          onPick={(t) =>
                            onToggle({ employee_id: e.id, date: day, shift_type_id: t.id })
                          }
                        />
                        {free.length > 0 && (
                          <p className="text-[11px] leading-tight text-green-700">
                            Đăng ký: {free.map((t) => t.name).join(", ")}
                          </p>
                        )}
                      </div>
                    </td>
                  );
                })}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  );
}

function AddShift({
  label,
  compact,
  types,
  free,
  onPick,
}: {
  label: string;
  compact: boolean;
  types: ShiftType[];
  free: ShiftType[];
  onPick: (t: ShiftType) => void;
}) {
  const [open, setOpen] = useState(false);
  if (types.length === 0) return null;
  const ok = types.filter((t) => coveredBy(t, free));
  const rest = types.filter((t) => !coveredBy(t, free));
  return (
    <Popover open={open} onOpenChange={setOpen}>
      <PopoverTrigger
        aria-label={label}
        className={`grid w-full place-items-center rounded-lg border border-dashed text-muted-foreground hover:bg-muted ${compact ? "h-7" : "min-h-14"}`}
      >
        <span className="flex flex-col items-center">
          <Plus className="size-4" />
        </span>
      </PopoverTrigger>
      <PopoverContent className="w-64 p-2" align="start">
        {ok.length > 0 && (
          <p className="px-2 py-1 text-xs font-semibold text-green-700">Rảnh theo đăng ký</p>
        )}
        {ok.map((t) => (
          <ShiftOption
            key={t.id}
            t={t}
            onPick={(x) => {
              setOpen(false);
              onPick(x);
            }}
          />
        ))}
        {rest.length > 0 && (
          <p className="px-2 py-1 text-xs font-semibold text-muted-foreground">
            {ok.length > 0 ? "Ca khác (ngoài giờ đăng ký)" : "Chưa đăng ký ca nào trùng giờ"}
          </p>
        )}
        {rest.map((t) => (
          <ShiftOption
            key={t.id}
            t={t}
            onPick={(x) => {
              setOpen(false);
              onPick(x);
            }}
          />
        ))}
      </PopoverContent>
    </Popover>
  );
}
function ShiftOption({ t, onPick }: { t: ShiftType; onPick: (t: ShiftType) => void }) {
  return (
    <button
      type="button"
      className="flex w-full justify-between rounded px-2 py-1.5 text-left text-sm hover:bg-muted"
      onClick={() => onPick(t)}
    >
      <span>{t.name}</span>
      <span className="tabular-nums text-muted-foreground">
        {t.start}–{t.end}
      </span>
    </button>
  );
}
