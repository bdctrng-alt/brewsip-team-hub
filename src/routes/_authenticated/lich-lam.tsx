import { createFileRoute } from "@tanstack/react-router";
import { useMemo, useState } from "react";
import { confirmLeave } from "@/lib/unsaved";
import { z } from "zod";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { ChevronLeft, ChevronRight, Check, Plus } from "lucide-react";
import {
  getScheduleWeek,
  publishSchedule,
  saveRegistration,
  saveSchedule,
  saveShiftType,
} from "@/lib/schedule.functions";
import {
  addDays,
  cellKey,
  coveredBy,
  dayLabel,
  daysOffRuns,
  formatDeadline,
  shortDate,
  missPoints,
  overlaps,
  pickKey,
  runLabel,
  shiftHours,
  weekDays,
  weekLabel,
  weekStartOf,
  type DayRun,
  type ScheduleWeek,
  type ShiftType,
  type Pick,
} from "@/lib/schedule";
import { localDate } from "@/lib/performance";
import { useUnsavedWarning } from "@/components/useUnsavedWarning";
import { StaffingNeeds } from "@/components/StaffingNeeds";
import { SuggestSchedule } from "@/components/SuggestSchedule";
import { ExtraShiftNotice } from "@/components/ExtraShiftNotice";
import { ScheduleGrid, ScheduleView } from "@/components/ScheduleGrid";
import { AttendanceTab } from "@/components/AttendanceAdmin";
import { RegisterReminder } from "@/components/RegisterReminder";
import { RequestsNotice, ShiftRequestsTab } from "@/components/ShiftRequests";
import { PageHeader } from "@/components/AppShell";
import { PickStoreNotice, useStore } from "@/components/StoreContext";
import { useAuth } from "@/components/AuthProvider";
import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";

export const Route = createFileRoute("/_authenticated/lich-lam")({
  validateSearch: z.object({
    week: z.string().default("").catch(""),
    tab: z
      .enum(["", "dang-ky", "xep-lich", "lich", "xin-nghi", "cham-cong", "khung-ca"])
      .default("")
      .catch(""),
  }),
  head: () => ({
    meta: [
      { title: "Lịch làm — Brewsip Staff" },
      { name: "description", content: "Đăng ký ca và lịch làm · Brewsip Coffee" },
      { property: "og:title", content: "Lịch làm — Brewsip Staff" },
      { property: "og:description", content: "Đăng ký ca và lịch làm · Brewsip Coffee" },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: SchedulePage,
});

function useWrite<T>(action: (d: T) => Promise<unknown>, onSaved?: () => void) {
  const client = useQueryClient();
  const [error, setError] = useState("");
  const [saved, setSaved] = useState(false);
  const m = useMutation({
    mutationFn: async (d: T) => {
      try {
        await action(d);
        return "";
      } catch (e) {
        return e instanceof Error ? e.message : "Không lưu được dữ liệu.";
      }
    },
    onMutate: () => setSaved(false),
    onSuccess: async (err) => {
      setError(err);
      if (err) {
        // A refused save usually means someone else changed the week: fetch it so the page can offer it.
        void client.invalidateQueries({ queryKey: ["v1-schedule"] });
        return;
      }
      setSaved(true);
      await Promise.all(
        ["v1-schedule", "v1-my-shifts"].map((k) => client.invalidateQueries({ queryKey: [k] })),
      );
      onSaved?.();
    },
  });
  return { ...m, error, saved };
}

function SchedulePage() {
  const { store } = useStore();
  const { access } = useAuth();
  const s = Route.useSearch();
  const navigate = Route.useNavigate();
  const today = localDate();
  const thisWeek = weekStartOf(today);
  const nextWeek = addDays(thisWeek, 7);
  // Opening the menu shows this week; only the "Đăng ký ca" tab starts on next week (staff register next week only).
  const week = /^\d{4}-\d{2}-\d{2}$/.test(s.week)
    ? weekStartOf(s.week)
    : s.tab === "dang-ky"
      ? nextWeek
      : thisWeek;
  const fetchWeek = useServerFn(getScheduleWeek);
  const q = useQuery({
    queryKey: ["v1-schedule", access?.userId, store, week],
    queryFn: () => fetchWeek({ data: { store, week } }),
    enabled: !!access && !!store && store !== "all",
    retry: false,
  });
  const go = (w: string) => navigate({ search: (p) => ({ ...p, week: w }) });
  const d = q.data;
  const defaultTab = d?.can_manage ? "xep-lich" : "lich";
  const tab = s.tab || defaultTab;

  return (
    <>
      <PageHeader title="Lịch làm" desc="Đăng ký ca, xếp lịch và xem lịch làm theo tuần" />
      <PickStoreNotice what="xem lịch làm" />
      <RegisterReminder
        today={today}
        except={tab === "dang-ky" && week === nextWeek ? store : undefined}
      />
      {store !== "all" && (
        <>
          <div className="mb-4 flex flex-wrap items-center gap-2">
            <Button
              variant="outline"
              size="icon"
              aria-label="Tuần trước"
              onClick={() => go(addDays(week, -7))}
            >
              <ChevronLeft className="size-4" />
            </Button>
            <span className="min-w-40 text-center font-semibold">Tuần {weekLabel(week)}</span>
            <Button
              variant="outline"
              size="icon"
              aria-label="Tuần sau"
              onClick={() => go(addDays(week, 7))}
            >
              <ChevronRight className="size-4" />
            </Button>
            <Button
              variant={week === thisWeek ? "default" : "outline"}
              size="sm"
              onClick={() => go(thisWeek)}
            >
              Tuần này
            </Button>
            <Button
              variant={week === nextWeek ? "default" : "outline"}
              size="sm"
              onClick={() => go(nextWeek)}
            >
              Tuần sau
            </Button>
          </div>
          {q.isLoading && <p className="text-sm text-muted-foreground">Đang tải…</p>}
          {q.error && <p role="alert">{q.error.message}</p>}
          {d && tab !== "xin-nghi" && (
            <RequestsNotice
              store={store}
              onOpen={() => navigate({ search: (p) => ({ ...p, tab: "xin-nghi" }) })}
            />
          )}
          {d && (
            <Tabs
              // automatic mode picks the tab again on focus and would ask about unsaved ticks twice
              activationMode="manual"
              value={tab}
              onValueChange={(v) => navigate({ search: (p) => ({ ...p, tab: v as never }) })}
            >
              <TabsList className="mb-4 flex-wrap">
                {d.my_employee_id && <TabsTrigger value="dang-ky">Đăng ký ca</TabsTrigger>}
                {d.can_manage && <TabsTrigger value="xep-lich">Xếp lịch</TabsTrigger>}
                <TabsTrigger value="lich">Lịch làm</TabsTrigger>
                {(d.my_employee_id || d.can_manage) && (
                  <TabsTrigger value="xin-nghi">Xin nghỉ / đổi ca</TabsTrigger>
                )}
                {d.can_manage && <TabsTrigger value="cham-cong">Duyệt công</TabsTrigger>}
                {d.can_manage && <TabsTrigger value="khung-ca">Khung ca</TabsTrigger>}
              </TabsList>
              <TabsContent value="dang-ky">
                <RegisterTab key={`${store}-${week}`} d={d} store={store} />
              </TabsContent>
              {d.can_manage && (
                <TabsContent value="xep-lich">
                  <ScheduleTab
                    key={`${store}-${week}`}
                    d={d}
                    store={store}
                    onNeeds={() => navigate({ search: (p) => ({ ...p, tab: "khung-ca" }) })}
                  />
                </TabsContent>
              )}
              <TabsContent value="lich">
                <ExtraShiftNotice
                  shifts={d.assignments.filter(
                    (a) =>
                      a.employee_id === d.my_employee_id &&
                      a.extra &&
                      !a.seen &&
                      d.status === "published",
                  )}
                />
                <WeekView d={d} />
              </TabsContent>
              <TabsContent value="xin-nghi">
                <ShiftRequestsTab store={store} />
              </TabsContent>
              {d.can_manage && (
                <TabsContent value="cham-cong">
                  <AttendanceTab
                    store={store}
                    onSchedule={(date) =>
                      navigate({ search: { week: weekStartOf(date), tab: "xep-lich" } })
                    }
                  />
                </TabsContent>
              )}
              {d.can_manage && (
                <TabsContent value="khung-ca">
                  <ShiftTypesTab d={d} store={store} />
                </TabsContent>
              )}
            </Tabs>
          )}
        </>
      )}
    </>
  );
}

const active = (d: ScheduleWeek) => d.shift_types.filter((t) => t.active);
const timeOf = (t: { start: string; end: string }) => `${t.start}–${t.end}`;

function Chip({
  on,
  onClick,
  disabled,
  children,
  hint,
}: {
  on: boolean;
  onClick: () => void;
  disabled?: boolean;
  children: React.ReactNode;
  hint?: string;
}) {
  return (
    <button
      type="button"
      aria-pressed={on}
      title={hint}
      disabled={disabled}
      onClick={onClick}
      className={`inline-flex items-center gap-1 rounded-full border px-3 py-1 text-sm transition disabled:opacity-50 ${
        on ? "border-primary bg-primary text-primary-foreground" : "bg-background hover:bg-muted"
      }`}
    >
      {on && <Check className="size-3.5" />}
      {children}
    </button>
  );
}

// ───────── Đăng ký ca ─────────
function RegisterTab({ d, store }: { d: ScheduleWeek; store: string }) {
  const [who, setWho] = useState(d.my_employee_id ?? "");
  const initial = (emp: string) =>
    new Set(
      d.registrations
        .filter((r) => r.employee_id === emp)
        .map((r) => cellKey(r.date, r.shift_type_id)),
    );
  const [picked, setPicked] = useState(() => initial(who));
  const [dirty, setDirty] = useState(false);
  useUnsavedWarning(dirty);
  // Days in a row without a shift, shown once after saving (Owner 2026-12-25: only a notice).
  const [gaps, setGaps] = useState<DayRun[]>([]);
  const { access } = useAuth();
  const action = useServerFn(saveRegistration);
  const m = useWrite(
    (data: Parameters<typeof action>[0]["data"]) => action({ data }),
    () => {
      setDirty(false);
      const off = d.off_context?.find((c) => c.employee_id === who);
      if (!off || d.can_manage) return;
      const days = [...picked].map((k) => k.split("|")[0]!);
      setGaps(
        daysOffRuns(d.week_start, off.from, new Set([...off.elsewhere, ...days]), d.off_min ?? 3),
      );
    },
  );
  const locked = !d.registration_open && !d.can_manage;
  const types = active(d);
  const toggle = (k: string) => {
    setDirty(true);
    setPicked((p) => {
      const n = new Set(p);
      if (n.has(k)) n.delete(k);
      else n.add(k);
      return n;
    });
  };
  return (
    <div className="space-y-4">
      <div className="rounded-xl border bg-card p-4 text-sm">
        <p>
          Chọn <b>tất cả các ca bạn làm được</b> trong tuần này. Hạn đăng ký:{" "}
          <b>{formatDeadline(d.deadline)}</b>.
        </p>
        {!d.can_manage && d.registration_open && missPoints(d, who) > 0 && (
          <p className="mt-1">
            Hết hạn mà không đăng ký ca nào thì bị trừ <b>{missPoints(d, who)} điểm</b>.
          </p>
        )}
        {!d.registration_open &&
          (d.next_week && d.week_start > d.next_week ? (
            <p className="mt-1 text-amber-700">
              Tuần này chưa mở đăng ký. Nhân viên chỉ đăng ký được tuần sau (tuần bắt đầu{" "}
              {shortDate(d.next_week)}).
              {d.can_manage && " Bạn là Quản lý nên vẫn sửa được."}
            </p>
          ) : d.can_manage ? (
            <p className="mt-1 text-amber-700">
              Đã hết hạn đăng ký. Bạn là Quản lý nên vẫn sửa được.
            </p>
          ) : (
            <p
              role="alert"
              className="mt-2 rounded-lg border border-red-300 bg-red-50 p-3 font-semibold text-red-900"
            >
              Đã hết hạn đăng ký ca. Muốn đăng ký hoặc đổi ca, bạn phải báo Quản lý để được xếp.
            </p>
          ))}
        {d.can_manage && d.employees.length > 0 && (
          <div className="mt-3 max-w-sm">
            <Label htmlFor="reg-who">Đăng ký cho</Label>
            <select
              id="reg-who"
              className="mt-1 h-9 w-full rounded-md border bg-background px-2"
              value={who}
              onChange={(e) => {
                if (dirty && !confirmLeave()) return;
                setDirty(false);
                setWho(e.target.value);
                setPicked(initial(e.target.value));
              }}
            >
              {d.employees.map((p) => (
                <option key={p.id} value={p.id}>
                  {p.name}
                  {p.id === d.my_employee_id ? " (tôi)" : ""}
                </option>
              ))}
            </select>
          </div>
        )}
      </div>
      {types.length === 0 && (
        <p className="text-sm">Cửa hàng chưa có khung ca. Nhờ Quản lý thêm ở tab Khung ca.</p>
      )}
      <div className="grid gap-3 md:grid-cols-2">
        {weekDays(d.week_start).map((day) => (
          <section key={day} className="rounded-xl border bg-card p-4" aria-label={dayLabel(day)}>
            <h3 className="mb-2 font-semibold">{dayLabel(day)}</h3>
            <div className="flex flex-wrap gap-2">
              {types.map((t) => {
                const k = cellKey(day, t.id);
                return (
                  <Chip key={k} on={picked.has(k)} disabled={locked} onClick={() => toggle(k)}>
                    {t.name} <span className="opacity-75">{timeOf(t)}</span>
                  </Chip>
                );
              })}
            </div>
          </section>
        ))}
      </div>
      <div className="flex items-center gap-3">
        <Button
          disabled={locked || m.isPending || !who}
          onClick={() =>
            m.mutate({
              store,
              week: d.week_start,
              employee: who === d.my_employee_id ? null : who,
              items: [...picked].map((k) => {
                const [date, shift_type_id] = k.split("|");
                return { date: date!, shift_type_id: shift_type_id! };
              }),
            })
          }
        >
          Lưu đăng ký ({picked.size} ca)
        </Button>
        {dirty && !m.isPending && (
          <span className="text-sm text-amber-700">Chưa lưu. Bấm Lưu đăng ký thì mới tính.</span>
        )}
        {m.saved && !dirty && !m.error && <span className="text-sm text-green-700">Đã lưu.</span>}
        {m.error && <p role="alert">{m.error}</p>}
      </div>
      <Dialog open={gaps.length > 0} onOpenChange={(open) => !open && setGaps([])}>
        <DialogContent>
          <DialogTitle>Đã lưu lịch đăng ký</DialogTitle>
          <DialogDescription className="text-base text-foreground">
            Bạn đang nghỉ {gaps.map(runLabel).join(" và ")}, hãy báo trước với Quản lý.
          </DialogDescription>
          {(access?.stores.filter((x) => x.is_active).length ?? 0) > 1 && (
            <p className="text-sm text-muted-foreground">
              Nếu những ngày này bạn làm ở cửa hàng khác thì nhớ đăng ký ở cửa hàng đó.
            </p>
          )}
          <Button className="justify-self-end" onClick={() => setGaps([])}>
            Đã hiểu
          </Button>
        </DialogContent>
      </Dialog>
    </div>
  );
}

// ───────── Xếp lịch (Quản lý trở lên) ─────────

function ScheduleTab({
  d,
  store,
  onNeeds,
}: {
  d: ScheduleWeek;
  store: string;
  onNeeds: () => void;
}) {
  const [picks, setPicks] = useState(() => new Set(d.assignments.map(pickKey)));
  const [dirty, setDirty] = useState(false);
  // Unsaved ticks from "Gợi ý lịch". Once the manager ticks the shift by hand or saves, it is theirs.
  const [suggested, setSuggested] = useState<Set<string>>(() => new Set());
  const [refused, setRefused] = useState<Set<string>>(() => new Set());
  const [stale, setStale] = useState(false);
  // The saved week these ticks started from. A newer one replaces them only when nothing is unsaved.
  const [base, setBase] = useState(d);
  const reload = () => {
    setBase(d);
    setPicks(new Set(d.assignments.map(pickKey)));
    setSuggested(new Set());
    setRefused(new Set());
    setStale(false);
    setDirty(false);
  };
  if (base !== d && !dirty) reload();
  useUnsavedWarning(dirty);
  const save = useServerFn(saveSchedule);
  const pub = useServerFn(publishSchedule);
  const ms = useWrite(
    (data: Parameters<typeof save>[0]["data"]) => save({ data }),
    () => {
      setDirty(false);
      setSuggested(new Set());
    },
  );
  const newer = dirty && !ms.isPending && base.updated_at !== d.updated_at;
  const mp = useWrite((data: Parameters<typeof pub>[0]["data"]) => pub({ data }));
  const types = useMemo(() => {
    const used = new Set(d.assignments.map((a) => a.shift_type_id));
    return d.shift_types.filter((t) => t.active || used.has(t.id));
  }, [d]);
  const typeById = useMemo(() => new Map(d.shift_types.map((t) => [t.id, t])), [d]);
  const name = useMemo(() => new Map(d.employees.map((e) => [e.id, e.name])), [d]);
  const registered = useMemo(() => new Set(d.registrations.map(pickKey)), [d]);
  // Free hours per person per day = the shifts they registered (any shift inside is fine).
  const freeHours = useMemo(() => {
    const m = new Map<string, { start: string; end: string }[]>();
    for (const r of d.registrations) {
      const t = d.shift_types.find((x) => x.id === r.shift_type_id);
      if (!t) continue;
      const k = `${r.employee_id}|${r.date}`;
      m.set(k, [...(m.get(k) ?? []), t]);
    }
    return m;
  }, [d]);
  const isFree = (p: Pick) => {
    const t = typeById.get(p.shift_type_id);
    return !!t && coveredBy(t, freeHours.get(`${p.employee_id}|${p.date}`) ?? []);
  };
  const items = () =>
    [...picks].map((k) => {
      const [employee_id, date, shift_type_id] = k.split("|");
      return { employee_id: employee_id!, date: date!, shift_type_id: shift_type_id! };
    });
  // Same person, same day, overlapping hours: shown before saving (the database refuses it too).
  const clash = (p: Pick) => {
    const t = typeById.get(p.shift_type_id);
    if (!t) return false;
    return items().some(
      (o) =>
        o.employee_id === p.employee_id &&
        o.date === p.date &&
        o.shift_type_id !== p.shift_type_id &&
        overlaps(t, typeById.get(o.shift_type_id) ?? t),
    );
  };
  const toggle = (p: Pick) => {
    setDirty(true);
    setStale(true);
    const key = pickKey(p);
    if (suggested.has(key)) setRefused((s) => new Set([...s, key]));
    else if (!picks.has(key)) setRefused((s) => new Set([...s].filter((k) => k !== key)));
    setSuggested((s) => new Set([...s].filter((k) => k !== key)));
    setPicks((s) => {
      const n = new Set(s);
      const k = pickKey(p);
      if (n.has(k)) n.delete(k);
      else n.add(k);
      return n;
    });
  };
  const total = picks.size;
  const hasClash = items().some(clash);
  return (
    <div className="space-y-4">
      <div className="rounded-xl border bg-card p-4 text-sm">
        <p>
          Trạng thái:{" "}
          {d.status === "published" ? (
            <b className="text-green-700">Đã công bố, nhân viên đang thấy lịch này</b>
          ) : (
            <b className="text-amber-700">Bản nháp, nhân viên chưa thấy</b>
          )}
        </p>
        <p className="mt-1 text-muted-foreground">
          Mỗi hàng là một người, mỗi cột là một ngày. Bấm vào ô để chọn ca: tích một hoặc nhiều ca
          (ca người đó đã đăng ký rảnh hiện ở trên cùng), bỏ tích để bỏ ca. Thẻ ca hiện giờ Vào ca /
          Ra ca thật và đổi màu theo trạng thái. Xếp xong bấm <b>Lưu lịch</b>, rồi{" "}
          <b>Công bố lịch</b> để nhân viên thấy.
        </p>
      </div>
      <SuggestSchedule
        d={d}
        store={store}
        today={localDate()}
        picks={picks}
        suggested={suggested}
        refused={refused}
        stale={stale}
        onSuggest={(keys) => {
          if (keys.length > 0) setDirty(true);
          setPicks((s) => new Set([...[...s].filter((k) => !suggested.has(k)), ...keys]));
          setSuggested(new Set(keys));
          setStale(false);
        }}
        onUndo={() => {
          setPicks((s) => new Set([...s].filter((k) => !suggested.has(k))));
          setSuggested(new Set());
          setRefused(new Set());
          setStale(false);
        }}
        onNeeds={onNeeds}
      />
      <ScheduleGrid
        d={d}
        store={store}
        today={localDate()}
        picks={picks}
        suggested={suggested}
        onToggle={toggle}
      />
      <div className="sticky bottom-2 z-20 flex flex-wrap items-center gap-3 rounded-xl border bg-card p-3 shadow">
        <Button
          disabled={ms.isPending || hasClash || newer}
          onClick={() =>
            ms.mutate({ store, week: d.week_start, items: items(), expected: base.updated_at })
          }
        >
          Lưu lịch ({total} lượt)
        </Button>
        {d.status === "draft" ? (
          <Button
            variant="outline"
            disabled={mp.isPending || dirty}
            title={dirty ? "Lưu lịch trước rồi mới công bố" : undefined}
            onClick={() => mp.mutate({ store, week: d.week_start, publish: true })}
          >
            Công bố lịch
          </Button>
        ) : (
          <Button
            variant="outline"
            disabled={mp.isPending}
            onClick={() => mp.mutate({ store, week: d.week_start, publish: false })}
          >
            Chuyển về nháp
          </Button>
        )}
        {dirty && !newer && <span className="text-sm text-amber-700">Có thay đổi chưa lưu</span>}
        {newer && (
          <span role="alert" className="flex flex-wrap items-center gap-2 text-sm text-red-700">
            Tuần này vừa có người khác sửa. Phần bạn đang xếp chưa lưu.
            <Button size="sm" variant="outline" onClick={reload}>
              Bỏ phần chưa lưu, tải lịch mới
            </Button>
          </span>
        )}
        {hasClash && <span className="text-sm text-red-700">Có người bị xếp 2 ca trùng giờ</span>}
        {ms.saved && !dirty && !ms.error && <span className="text-sm text-green-700">Đã lưu.</span>}
        {((dirty && !newer && ms.error) || mp.error) && (
          <p role="alert">{(dirty && !newer && ms.error) || mp.error}</p>
        )}
      </div>
      {name.size === 0 && <p className="text-sm">Cửa hàng chưa có nhân viên đang làm.</p>}
    </div>
  );
}

// ───────── Lịch làm (xem) ─────────
function WeekView({ d }: { d: ScheduleWeek }) {
  if (d.status !== "published" && !d.can_manage)
    return <p className="text-sm text-muted-foreground">Lịch tuần này chưa được công bố.</p>;
  if (d.assignments.length === 0)
    return <p className="text-sm text-muted-foreground">Chưa xếp ai.</p>;
  return (
    <div className="space-y-3">
      {d.status !== "published" && (
        <p className="text-sm text-amber-700">Bản nháp, nhân viên chưa thấy lịch này.</p>
      )}
      <ScheduleView d={d} today={localDate()} />
    </div>
  );
}

// ───────── Khung ca (Quản lý trở lên) ─────────
function ShiftTypesTab({ d, store }: { d: ScheduleWeek; store: string }) {
  const [adding, setAdding] = useState(false);
  return (
    <div className="space-y-3">
      <StaffingNeeds key={store} store={store} week={d.week_start} />
      <h3 className="pt-2 font-semibold">Khung ca</h3>
      <p className="text-sm text-muted-foreground">
        Giờ của từng ca ở cửa hàng này. Sửa giờ ca chỉ áp dụng cho lịch xếp sau đó; lịch đã xếp giữ
        giờ cũ. Ca không dùng nữa thì bấm "Ngừng dùng", không xóa.
      </p>
      {d.shift_types.map((t) => (
        <ShiftTypeRow key={t.id} t={t} store={store} />
      ))}
      {adding ? (
        <ShiftTypeRow store={store} onDone={() => setAdding(false)} />
      ) : (
        <Button variant="outline" onClick={() => setAdding(true)}>
          <Plus className="size-4" /> Thêm ca
        </Button>
      )}
    </div>
  );
}

function ShiftTypeRow({ t, store, onDone }: { t?: ShiftType; store: string; onDone?: () => void }) {
  const [name, setName] = useState(t?.name ?? "");
  const [start, setStart] = useState(t?.start ?? "07:00");
  const [end, setEnd] = useState(t?.end ?? "12:00");
  const [sort, setSort] = useState(String(t?.sort ?? 10));
  const action = useServerFn(saveShiftType);
  const m = useWrite((data: Parameters<typeof action>[0]["data"]) => action({ data }), onDone);
  const id = t?.id ?? "new";
  const hours = end > start ? shiftHours(start, end) : 0;
  const submit = (activeNow: boolean) =>
    m.mutate({
      id: t?.id ?? null,
      store,
      name,
      start,
      end,
      sort: Number(sort) || 0,
      active: activeNow,
    });
  return (
    <form
      className={`grid items-end gap-2 rounded-xl border bg-card p-3 sm:grid-cols-[1fr_7rem_7rem_5rem_auto] ${
        t && !t.active ? "opacity-60" : ""
      }`}
      onSubmit={(e) => {
        e.preventDefault();
        submit(t?.active ?? true);
      }}
    >
      <div>
        <Label htmlFor={`n-${id}`}>Tên ca{t && !t.active ? " (đã ngừng dùng)" : ""}</Label>
        <Input
          id={`n-${id}`}
          value={name}
          maxLength={60}
          required
          onChange={(e) => setName(e.target.value)}
        />
      </div>
      <div>
        <Label htmlFor={`s-${id}`}>Bắt đầu</Label>
        <Input
          id={`s-${id}`}
          type="time"
          value={start}
          required
          onChange={(e) => setStart(e.target.value)}
        />
      </div>
      <div>
        <Label htmlFor={`e-${id}`}>Kết thúc</Label>
        <Input
          id={`e-${id}`}
          type="time"
          value={end}
          required
          onChange={(e) => setEnd(e.target.value)}
        />
      </div>
      <div>
        <Label htmlFor={`o-${id}`}>Thứ tự</Label>
        <Input
          id={`o-${id}`}
          inputMode="numeric"
          value={sort}
          onChange={(e) => setSort(e.target.value)}
        />
      </div>
      <div className="flex flex-wrap gap-2">
        <Button size="sm" disabled={m.isPending}>
          Lưu
        </Button>
        {t && (
          <Button
            size="sm"
            type="button"
            variant="outline"
            disabled={m.isPending}
            onClick={() => submit(!t.active)}
          >
            {t.active ? "Ngừng dùng" : "Dùng lại"}
          </Button>
        )}
        {!t && (
          <Button size="sm" type="button" variant="ghost" onClick={onDone}>
            Hủy
          </Button>
        )}
      </div>
      <p className="text-xs text-muted-foreground sm:col-span-5">
        {hours > 0 ? `${hours.toLocaleString("vi-VN")} giờ` : "Giờ kết thúc phải sau giờ bắt đầu"}
        {m.saved && !m.error && <span className="ml-2 text-green-700">Đã lưu.</span>}
        {m.error && (
          <span role="alert" className="ml-2 text-red-700">
            {m.error}
          </span>
        )}
      </p>
    </form>
  );
}
