import { useMemo, useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { ArrowDown, ArrowUp, ListOrdered, Plus, Star } from "lucide-react";
import { HolidayMark, useHolidayMarks } from "@/components/HolidayNotice";
import { Help } from "@/components/Help";
import { useAttendanceDays } from "@/components/useAttendanceDays";
import { saveRowOrder } from "@/lib/schedule.functions";
import type { DayShift } from "@/lib/attendance";
import {
  SHIFT_STATE_LABEL,
  coveredBy,
  gridDayLabel,
  initials,
  isoWeekday,
  moveItem,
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
// shift is a coloured card with the real Vào ca / Ra ca times; clicking a cell opens tick boxes.
// Changes stay local until "Lưu lịch" (the parent keeps the picks).

const STATE_CLASS: Record<ShiftState | "new" | "suggested", string> = {
  upcoming: "border-slate-300 bg-slate-50 text-slate-600",
  working: "border-sky-300 bg-sky-50 text-sky-900",
  ontime: "border-green-300 bg-green-50 text-green-900",
  late: "border-amber-300 bg-amber-50 text-amber-900",
  open: "border-red-300 bg-red-50 text-red-900",
  absent: "border-red-300 bg-red-50 text-red-900",
  leave: "border-violet-300 bg-violet-50 text-violet-900",
  new: "border-dashed border-primary bg-primary/5 text-foreground",
  suggested: "border-dashed border-fuchsia-600 bg-fuchsia-50 text-fuchsia-950",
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

/** Phones show one day at a time ("" = the whole week, scrolling sideways); wider screens always the week. */
function usePhoneDay(days: string[], today: string) {
  const first = days.includes(today) ? today : days[0]!;
  const [picked, setPicked] = useState<string | null>(null);
  const day = picked === "" || (picked && days.includes(picked)) ? picked : first;
  const chip = (value: string, text: string) => (
    <button
      key={value || "week"}
      type="button"
      aria-pressed={day === value}
      className={`min-h-10 shrink-0 rounded-lg border px-3 text-sm ${day === value ? "border-primary bg-primary text-primary-foreground" : "bg-card"}`}
      onClick={() => setPicked(value)}
    >
      {text}
    </button>
  );
  return {
    day,
    hide: (d: string) => (day && d !== day ? "hidden sm:table-cell" : ""),
    tabs: (
      <div className="flex gap-1.5 overflow-x-auto pb-1 sm:hidden" aria-label="Chọn ngày">
        {days.map((d) => chip(d, gridDayLabel(d)))}
        {chip("", "Cả tuần")}
      </div>
    ),
  };
}

export function ScheduleGrid({
  d,
  store,
  today,
  picks,
  suggested,
  onToggle,
}: {
  d: ScheduleWeek;
  store: string;
  today: string;
  picks: Set<string>;
  /** Unsaved ticks the app proposed ("Gợi ý lịch"), shown apart from the manager's own. */
  suggested: Set<string>;
  onToggle: (p: Pick) => void;
}) {
  const days = weekDays(d.week_start);
  const phone = usePhoneDay(days, today);
  const holiday = useHolidayMarks(d.week_start, store);
  // Real check-in/out only exists up to today; a future week needs no request.
  const last = days[days.length - 1]!;
  const att = useAttendanceDays(store, days[0]!, last < today ? last : today);
  const byAssignment = useMemo(() => {
    const m = new Map<string, DayShift>();
    for (const day of att.data ?? []) for (const s of day.shifts) m.set(s.assignment_id, s);
    return m;
  }, [att.data]);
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

  // Owner 2026-12-18: the order of people is set by hand (▲▼), per store, by Quản lý trở lên (SQL 27).
  const client = useQueryClient();
  const saveOrder = useServerFn(saveRowOrder);
  const [order, setOrder] = useState<string[] | null>(null);
  const [orderErr, setOrderErr] = useState("");
  const byId = useMemo(() => new Map(d.employees.map((e) => [e.id, e])), [d]);
  const rows = order ? order.flatMap((id) => byId.get(id) ?? []) : d.employees;
  const save = useMutation({
    mutationFn: (ids: string[]) => saveOrder({ data: { store, ids } }),
    onSuccess: async () => {
      setOrderErr("");
      await client.invalidateQueries({ queryKey: ["v1-schedule"] });
      setOrder(null);
    },
    onError: (e) => setOrderErr(e instanceof Error ? e.message : "Không lưu được thứ tự."),
  });

  return (
    <div className="space-y-2">
      <div className="flex flex-wrap items-center gap-2">
        {order ? (
          <>
            <span className="text-sm">Bấm ▲ ▼ để đổi chỗ, xong bấm Lưu thứ tự.</span>
            <button
              type="button"
              className="rounded-md bg-primary px-3 py-1.5 text-sm font-medium text-primary-foreground disabled:opacity-50"
              disabled={save.isPending}
              onClick={() => save.mutate(order)}
            >
              Lưu thứ tự
            </button>
            <button
              type="button"
              className="rounded-md border px-3 py-1.5 text-sm"
              onClick={() => {
                setOrder(null);
                setOrderErr("");
              }}
            >
              Hủy
            </button>
          </>
        ) : (
          <button
            type="button"
            className="inline-flex items-center gap-1.5 rounded-md border px-3 py-1.5 text-sm hover:bg-muted"
            onClick={() => setOrder(d.employees.map((e) => e.id))}
          >
            <ListOrdered className="size-4" /> Sắp xếp thứ tự nhân viên
          </button>
        )}
        {att.error && (
          <span role="alert" className="text-sm text-red-700">
            Chưa tải được giờ vào/ra thật, màu của ca có thể chưa đúng. Tải lại trang để thử lại.
          </span>
        )}
        {orderErr && <span className="text-sm text-red-700">{orderErr}</span>}
      </div>
      <Help title="Màu của ca nghĩa là gì?">
        <div className="flex flex-wrap gap-2 text-xs">
          {(["upcoming", "working", "ontime", "late", "open", "leave"] as const).map((s) => (
            <span key={s} className={`rounded-md border px-2 py-0.5 ${STATE_CLASS[s]}`}>
              {s === "open" ? "Quên Ra ca / vắng" : SHIFT_STATE_LABEL[s]}
            </span>
          ))}
          <span className={`rounded-md border px-2 py-0.5 ${STATE_CLASS.new}`}>
            Mới xếp, chưa lưu
          </span>
          {suggested.size > 0 && (
            <span className={`rounded-md border px-2 py-0.5 ${STATE_CLASS.suggested}`}>
              App gợi ý, chưa lưu
            </span>
          )}
          <span className="px-1 py-0.5 text-muted-foreground">
            “ngoài giờ ĐK” = xếp vào giờ người đó không đăng ký
          </span>
        </div>
      </Help>
      {phone.tabs}
      <div className="overflow-x-auto rounded-xl border bg-card">
        <table
          className={`w-full table-fixed sm:min-w-[980px] ${phone.day ? "" : "min-w-[980px]"} border-collapse text-sm`}
        >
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
                    className={`${phone.hide(day)} px-2 py-3 text-center font-semibold ${isToday ? "text-green-700" : sun ? "text-red-600" : "text-muted-foreground"}`}
                  >
                    {gridDayLabel(day)}
                    {isToday && (
                      <Star className="ml-1 inline size-3.5 fill-current" aria-label="hôm nay" />
                    )}
                    <HolidayMark times={holiday.get(day)} />
                  </th>
                );
              })}
            </tr>
          </thead>
          <tbody>
            {rows.map((e, i) => (
              <tr key={e.id} className="border-b last:border-0">
                <th
                  scope="row"
                  className="sticky left-0 z-10 bg-card px-2 py-1 text-left font-medium"
                >
                  <div className="flex items-center gap-2">
                    {order ? (
                      <span className="flex shrink-0 flex-col">
                        <button
                          type="button"
                          aria-label={`Đưa ${e.name} lên`}
                          disabled={i === 0}
                          className="rounded p-0.5 hover:bg-muted disabled:opacity-30"
                          onClick={() => setOrder((o) => (o ? moveItem(o, i, -1) : o))}
                        >
                          <ArrowUp className="size-3.5" />
                        </button>
                        <button
                          type="button"
                          aria-label={`Đưa ${e.name} xuống`}
                          disabled={i === rows.length - 1}
                          className="rounded p-0.5 hover:bg-muted disabled:opacity-30"
                          onClick={() => setOrder((o) => (o ? moveItem(o, i, 1) : o))}
                        >
                          <ArrowDown className="size-3.5" />
                        </button>
                      </span>
                    ) : (
                      <span
                        aria-hidden
                        className={`grid size-7 shrink-0 place-items-center rounded-full text-[11px] font-bold text-white ${avatarColor(e.id)}`}
                      >
                        {initials(e.name)}
                      </span>
                    )}
                    <span className="min-w-0 leading-tight">
                      <span className="block">{e.name}</span>
                      {e.position && (
                        <span className="block text-[11px] font-normal text-muted-foreground">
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
                      className={`${phone.hide(day)} p-1 align-top ${day === today ? "bg-green-50/40" : ""}`}
                    >
                      <CellPicker
                        label={`Chọn ca cho ${e.name} ngày ${gridDayLabel(day)}`}
                        types={types.filter((t) => t.active || ps.some((p) => p.t.id === t.id))}
                        picked={new Set(ps.map((p) => p.t.id))}
                        free={free}
                        onToggle={(t) =>
                          onToggle({ employee_id: e.id, date: day, shift_type_id: t.id })
                        }
                      >
                        {ps.map((p) => {
                          const a = saved.get(pickKey(p));
                          const s = a ? byAssignment.get(a.id) : undefined;
                          const st: ShiftState | "new" | "suggested" = !a
                            ? suggested.has(pickKey(p))
                              ? "suggested"
                              : "new"
                            : s
                              ? shiftState(s)
                              : a.leave_reason
                                ? "leave"
                                : day < today
                                  ? "absent"
                                  : "upcoming";
                          const clash = ps.some((o) => o.t.id !== p.t.id && overlaps(o.t, p.t));
                          // Saved shifts use the database flag; a new pick is checked against the registered hours.
                          const extra = a ? a.extra : !coveredBy(p.t, free);
                          return (
                            <div
                              key={p.t.id}
                              title={
                                st === "new"
                                  ? "Mới xếp, chưa lưu"
                                  : st === "suggested"
                                    ? "App gợi ý, chưa lưu"
                                    : SHIFT_STATE_LABEL[st]
                              }
                              className={`rounded-md border px-1.5 py-0.5 text-left leading-tight ${clash ? "border-2 border-red-600" : ""} ${STATE_CLASS[st]}`}
                            >
                              <div className="font-medium">{p.t.name}</div>
                              <div className="text-xs tabular-nums">
                                {s?.record?.check_in
                                  ? `${hm(s.record.check_in)} – ${s.record.check_out ? hm(s.record.check_out) : "--:--"}`
                                  : `${p.t.start} – ${p.t.end}`}
                              </div>
                              {st === "suggested" && (
                                <div className="text-[11px] font-semibold text-fuchsia-700">
                                  Gợi ý
                                </div>
                              )}
                              {st === "leave" && (
                                <div className="text-[11px]">
                                  {(s?.leave_reason ?? a?.leave_reason ?? "Nghỉ có phép").slice(
                                    0,
                                    40,
                                  )}
                                </div>
                              )}
                              {(extra || clash) && (
                                <div className="text-[11px]">
                                  {clash ? "trùng giờ" : extra ? "ngoài giờ ĐK" : ""}
                                  {a?.extra && d.status === "published" && !clash
                                    ? a.seen
                                      ? " · đã xem"
                                      : " · chưa xem"
                                    : ""}
                                </div>
                              )}
                            </div>
                          );
                        })}
                        {free.length > 0 && (
                          <p className="text-left text-[11px] leading-tight text-green-700">
                            Đăng ký: {free.map((t) => t.name).join(", ")}
                          </p>
                        )}
                      </CellPicker>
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

// The whole cell opens one list with tick boxes (Owner 2026-12-18: no extra "+" under a shift;
// tick several shifts at once and they all show in the same cell). Ticking adds, unticking removes.
function CellPicker({
  label,
  types,
  picked,
  free,
  onToggle,
  children,
}: {
  label: string;
  types: ShiftType[];
  picked: Set<string>;
  free: ShiftType[];
  onToggle: (t: ShiftType) => void;
  children: React.ReactNode;
}) {
  const [open, setOpen] = useState(false);
  // Owner 2026-12-18: no overlapping shifts. Ticking a shift unticks the ones that overlap it
  // (tick Ca Sáng → Full sáng is dropped). The server also refuses to save overlaps.
  const tick = (t: ShiftType) => {
    if (!picked.has(t.id))
      for (const o of types) if (o.id !== t.id && picked.has(o.id) && overlaps(o, t)) onToggle(o);
    onToggle(t);
  };
  const ok = types.filter((t) => coveredBy(t, free));
  const rest = types.filter((t) => !coveredBy(t, free));
  const empty = picked.size === 0;
  return (
    <Popover open={open} onOpenChange={setOpen}>
      <PopoverTrigger
        aria-label={label}
        className={`flex min-h-10 w-full flex-col gap-1 rounded-lg p-0.5 hover:bg-muted/60 ${open ? "ring-2 ring-primary" : ""}`}
      >
        {empty && (
          <span className="grid min-h-9 w-full place-items-center rounded-lg border border-dashed text-muted-foreground">
            <Plus className="size-4" />
          </span>
        )}
        {children}
      </PopoverTrigger>
      <PopoverContent className="w-64 p-2" align="start">
        <p className="px-2 pb-1 text-xs text-muted-foreground">
          Tích chọn một hoặc nhiều ca. Ca trùng giờ sẽ tự bỏ tích. Bỏ tích để bỏ ca.
        </p>
        {ok.length > 0 && (
          <p className="px-2 py-1 text-xs font-semibold text-green-700">Rảnh theo đăng ký</p>
        )}
        {ok.map((t) => (
          <ShiftOption key={t.id} t={t} checked={picked.has(t.id)} onToggle={tick} />
        ))}
        {rest.length > 0 && (
          <p className="px-2 py-1 text-xs font-semibold text-muted-foreground">
            {ok.length > 0 ? "Ca khác (ngoài giờ đăng ký)" : "Chưa đăng ký ca nào trùng giờ"}
          </p>
        )}
        {rest.map((t) => (
          <ShiftOption key={t.id} t={t} checked={picked.has(t.id)} onToggle={tick} />
        ))}
        <button
          type="button"
          className="mt-1 w-full rounded-md bg-primary px-2 py-1.5 text-sm font-medium text-primary-foreground"
          onClick={() => setOpen(false)}
        >
          Xong
        </button>
      </PopoverContent>
    </Popover>
  );
}
function ShiftOption({
  t,
  checked,
  onToggle,
}: {
  t: ShiftType;
  checked: boolean;
  onToggle: (t: ShiftType) => void;
}) {
  return (
    <label className="flex w-full cursor-pointer items-center gap-2 rounded px-2 py-1.5 text-sm hover:bg-muted">
      <input
        type="checkbox"
        className="size-4 accent-primary"
        checked={checked}
        onChange={() => onToggle(t)}
      />
      <span className="flex-1">{t.name}</span>
      <span className="tabular-nums text-muted-foreground">
        {t.start}–{t.end}
      </span>
    </label>
  );
}

// Lịch làm (xem) as the same week grid (Owner 2026-12-18): read only, one row per person who has a
// shift this week, one column per day. Cards are coloured by time of day so the week reads at a glance;
// your own row comes first and is highlighted.
const PART_CLASS = {
  sang: "border-amber-300 bg-amber-50 text-amber-900",
  chieu: "border-sky-300 bg-sky-50 text-sky-900",
  toi: "border-violet-300 bg-violet-50 text-violet-900",
} as const;
const PART_LABEL = { sang: "Buổi sáng", chieu: "Buổi chiều", toi: "Buổi tối" } as const;
function dayPart(start: string): keyof typeof PART_CLASS {
  const h = Number(start.slice(0, 2));
  return h < 12 ? "sang" : h < 17 ? "chieu" : "toi";
}

export function ScheduleView({
  d,
  store,
  today,
}: {
  d: ScheduleWeek;
  store: string;
  today: string;
}) {
  const days = weekDays(d.week_start);
  const phone = usePhoneDay(days, today);
  const holiday = useHolidayMarks(d.week_start, store);
  const withShift = new Set(d.assignments.map((a) => a.employee_id));
  // Same order as Xếp lịch (set by the manager); your own row is highlighted.
  const people = d.employees.filter((e) => withShift.has(e.id));
  const cell = (emp: string, day: string) =>
    d.assignments
      .filter((a) => a.employee_id === emp && a.date === day)
      .sort((a, b) => a.start.localeCompare(b.start));
  const perDay = (day: string) =>
    d.assignments.filter((a) => a.date === day && !a.leave_reason).length;
  return (
    <div className="space-y-2">
      <Help title="Màu của ca nghĩa là gì?">
        <div className="flex flex-wrap gap-2 text-xs">
          {(["sang", "chieu", "toi"] as const).map((p) => (
            <span key={p} className={`rounded-md border px-2 py-0.5 ${PART_CLASS[p]}`}>
              {PART_LABEL[p]}
            </span>
          ))}
          <span className={`rounded-md border px-2 py-0.5 ${STATE_CLASS.leave}`}>Nghỉ phép</span>
          <span className="px-1 py-0.5 text-muted-foreground">
            “xếp thêm” = ca ngoài giờ người đó đã đăng ký
          </span>
        </div>
      </Help>
      {phone.tabs}
      <div className="overflow-x-auto rounded-xl border bg-card">
        <table
          className={`w-full table-fixed sm:min-w-[900px] ${phone.day ? "" : "min-w-[900px]"} border-collapse text-sm`}
        >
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
                    className={`${phone.hide(day)} px-2 py-3 text-center font-semibold ${isToday ? "text-green-700" : sun ? "text-red-600" : "text-muted-foreground"}`}
                  >
                    {gridDayLabel(day)}
                    {isToday && (
                      <Star className="ml-1 inline size-3.5 fill-current" aria-label="hôm nay" />
                    )}
                    <HolidayMark times={holiday.get(day)} />
                    <span className="block text-[11px] font-normal text-muted-foreground">
                      {perDay(day)} ca
                    </span>
                  </th>
                );
              })}
            </tr>
          </thead>
          <tbody>
            {people.map((e) => {
              const me = e.id === d.my_employee_id;
              return (
                <tr
                  key={e.id}
                  className={`border-b last:border-0 ${me ? "bg-primary/5" : ""} ${phone.day && !cell(e.id, phone.day).length ? "hidden sm:table-row" : ""}`}
                >
                  <th
                    scope="row"
                    className={`sticky left-0 z-10 px-2 py-1 text-left font-medium ${me ? "bg-primary/10" : "bg-card"}`}
                  >
                    <div className="flex items-center gap-2">
                      <span
                        aria-hidden
                        className={`grid size-7 shrink-0 place-items-center rounded-full text-[11px] font-bold text-white ${avatarColor(e.id)}`}
                      >
                        {initials(e.name)}
                      </span>
                      <span className="leading-tight">
                        {e.name}
                        {me && <span className="text-primary"> (bạn)</span>}
                        {e.position && (
                          <span className="block text-xs font-normal text-muted-foreground">
                            {e.position}
                          </span>
                        )}
                      </span>
                    </div>
                  </th>
                  {days.map((day) => (
                    <td
                      key={day}
                      className={`${phone.hide(day)} p-1 align-top ${day === today ? "bg-green-50/40" : ""}`}
                    >
                      <div className="flex min-h-9 flex-col gap-1">
                        {cell(e.id, day).map((a) => (
                          <div
                            key={a.id}
                            title={a.leave_reason ? `Nghỉ có phép · ${a.leave_reason}` : undefined}
                            className={`rounded-md border px-1.5 py-0.5 leading-tight ${a.leave_reason ? STATE_CLASS.leave : PART_CLASS[dayPart(a.start)]}`}
                          >
                            <div className={`font-medium ${a.leave_reason ? "line-through" : ""}`}>
                              {a.shift_name}
                            </div>
                            <div className="text-xs tabular-nums">
                              {a.start} – {a.end}
                            </div>
                            {a.leave_reason && (
                              <div className="text-[11px] font-semibold">
                                Nghỉ phép
                                <span className="block font-normal">
                                  {a.leave_reason.slice(0, 40)}
                                </span>
                              </div>
                            )}
                            {a.extra && (
                              <div className="text-[11px]">
                                xếp thêm
                                {d.can_manage && d.status === "published"
                                  ? a.seen
                                    ? " · đã xem"
                                    : " · chưa xem"
                                  : ""}
                              </div>
                            )}
                          </div>
                        ))}
                      </div>
                    </td>
                  ))}
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
    </div>
  );
}
