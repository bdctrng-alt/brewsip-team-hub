import { useState } from "react";
import { Link, useNavigate } from "@tanstack/react-router";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { CalendarDays, ChevronRight, ClipboardCheck, QrCode, Wallet } from "lucide-react";
import { getMyAttendance } from "@/lib/attendance.functions";
import { vnTime } from "@/lib/attendance";
import { getOperationalProgress, listChecklists } from "@/lib/operations.functions";
import { getMyPayMonth } from "@/lib/payroll.functions";
import { localDate } from "@/lib/performance";
import { formatVnd } from "@/lib/raise";
import { addDays, dayLabel } from "@/lib/schedule";
import { getMyShifts } from "@/lib/schedule.functions";
import { nextPunch, todayLines, type TodayLine } from "@/lib/staff-home";
import { PageHeader } from "@/components/AppShell";
import { ApprovalInbox } from "@/components/ApprovalInbox";
import { useAuth } from "@/components/AuthProvider";
import { ShiftDetails } from "@/components/ChecklistForms";
import { ExtraShiftNotice } from "@/components/ExtraShiftNotice";
import { LoadError } from "@/components/LoadError";
import { MyKpiCard } from "@/components/MyKpiCard";
import { RegisterReminder } from "@/components/RegisterReminder";
import { RequestsNotice } from "@/components/ShiftRequests";
import { useStore } from "@/components/StoreContext";
import { ViolationNotice } from "@/components/ViolationNotice";

const CARD = "mb-4 rounded-xl border bg-card p-4";
const MORE = "inline-flex min-h-10 items-center text-sm text-primary underline underline-offset-2";
const TONE: Record<TodayLine["tone"], string> = {
  todo: "text-amber-700",
  working: "text-blue-700",
  done: "text-green-700",
  leave: "text-violet-700",
};

/**
 * Owner 2026-12-23: Tổng quan for Nhân viên and Trưởng ca holds only what they use every day:
 * notices, today's shift, checklist, own pay and KPI points. Store figures stay on the
 * Quản lý-and-above page (routes/_authenticated/index.tsx).
 */
export function StaffHome() {
  const { access } = useAuth();
  const { store } = useStore();
  const navigate = useNavigate();
  const today = localDate();
  const userId = access?.userId;
  const manyStores = (access?.stores.length ?? 0) > 1;

  const shiftsFn = useServerFn(getMyShifts);
  const shifts = useQuery({
    queryKey: ["v1-my-shifts", userId, today],
    queryFn: () => shiftsFn({ data: { from: today, to: addDays(today, 13) } }),
    enabled: !!access,
    retry: false,
  });
  const punchesFn = useServerFn(getMyAttendance);
  const punches = useQuery({
    queryKey: ["v1-my-attendance", userId, today, "today"],
    queryFn: () => punchesFn({ data: { from: today, to: today } }),
    enabled: !!access,
    retry: false,
  });
  const now = vnTime(new Date().toISOString());
  const todayShifts = (shifts.data ?? []).filter((s) => s.date === today);
  const coming = (shifts.data ?? []).filter((s) => s.date > today).slice(0, 3);
  const lines = todayLines(todayShifts, punches.data ?? [], now);
  const next = nextPunch(lines, todayShifts, now);
  const failed = shifts.error ?? punches.error;

  return (
    <>
      <PageHeader title="Tổng quan" desc={`Hôm nay, ${dayLabel(today)}`} />
      <RegisterReminder today={today} />
      <ViolationNotice />
      <ExtraShiftNotice shifts={(shifts.data ?? []).filter((x) => x.extra && !x.seen)} />
      <RequestsNotice
        store={store}
        onOpen={() => void navigate({ href: "/lich-lam?tab=xin-nghi" })}
      />
      <ApprovalInbox />

      {failed ? (
        <LoadError
          text={failed.message}
          onRetry={() => {
            void shifts.refetch();
            void punches.refetch();
          }}
        />
      ) : (
        <section className={CARD} aria-label="Ca hôm nay">
          <h2 className="mb-2 flex items-center gap-2 font-semibold">
            <CalendarDays className="size-5" /> Ca hôm nay
          </h2>
          {shifts.isPending || punches.isPending ? (
            <p className="text-sm text-muted-foreground">Đang tải…</p>
          ) : lines.length === 0 ? (
            <p className="text-sm">Hôm nay bạn không có ca trong lịch.</p>
          ) : (
            <ul className="space-y-2">
              {lines.map((l) => (
                <li key={l.key}>
                  <p className="text-lg font-semibold">
                    {l.title}
                    {manyStores && l.store && (
                      <span className="text-sm font-normal text-muted-foreground">
                        {" "}
                        · {l.store}
                      </span>
                    )}
                  </p>
                  <p className={`text-sm font-medium ${TONE[l.tone]}`}>{l.text}</p>
                </li>
              ))}
            </ul>
          )}
          {next && (
            <p className="mt-3 flex items-start gap-2 rounded-lg bg-muted p-3 text-sm">
              <QrCode className="mt-0.5 size-5 shrink-0" />
              <span>
                Để <b>{next}</b>: mở camera điện thoại, quét mã QR trên máy ở quầy.
              </span>
            </p>
          )}
          {coming.length > 0 && (
            <div className="mt-3 border-t pt-3 text-sm">
              <h3 className="mb-1 font-medium text-muted-foreground">Ca sắp tới</h3>
              <ul className="space-y-1">
                {coming.map((x) => (
                  <li key={x.id}>
                    <b>{dayLabel(x.date)}</b>: {x.shift_name} {x.start}–{x.end}
                    {x.leave_reason && <span className="text-violet-700"> · nghỉ phép</span>}
                    {manyStores ? ` · ${x.store_name}` : ""}
                  </li>
                ))}
              </ul>
            </div>
          )}
          <div className="mt-1 flex flex-wrap gap-x-5">
            <Link to="/lich-lam" className={MORE}>
              Xem lịch / đăng ký ca
            </Link>
            <Link to="/cham-cong" className={MORE}>
              Giờ công của bạn
            </Link>
          </div>
        </section>
      )}
      <TodayChecklists today={today} />
      <PaySoFar month={today.slice(0, 7)} />
      <MyKpiCard compact />
      <TrainingLeft />
    </>
  );
}

function TodayChecklists({ today }: { today: string }) {
  const { access } = useAuth();
  const fetch = useServerFn(listChecklists);
  const [open, setOpen] = useState<string | null>(null);
  const data = { date: today, page: 1 };
  const q = useQuery({
    queryKey: ["v1-checklists", access?.userId, data],
    queryFn: () => fetch({ data }),
    enabled: !!access,
    retry: false,
  });
  if (q.error) return <LoadError text={q.error.message} onRetry={() => void q.refetch()} />;
  const runs = q.data?.runs ?? [];
  const manyStores = new Set(runs.map((r) => r.store_id)).size > 1;
  return (
    <section className={CARD} aria-label="Checklist hôm nay">
      <h2 className="mb-2 flex items-center gap-2 font-semibold">
        <ClipboardCheck className="size-5" /> Checklist hôm nay
      </h2>
      {q.isPending ? (
        <p className="text-sm text-muted-foreground">Đang tải…</p>
      ) : runs.length === 0 ? (
        <p className="text-sm">Chưa có checklist nào được mở hôm nay.</p>
      ) : (
        <ul className="divide-y overflow-hidden rounded-lg border">
          {runs.map((r) => (
            <li key={r.id}>
              <button
                type="button"
                onClick={() => setOpen(r.id)}
                className="flex min-h-12 w-full items-center gap-3 px-3 py-2 text-left hover:bg-accent focus-visible:outline-2"
              >
                <span className="flex-1 font-medium">
                  {r.template_snapshot.name}
                  {r.shift && r.shift !== r.template_snapshot.name ? ` · ${r.shift}` : ""}
                  {manyStores && (
                    <span className="block text-xs font-normal text-muted-foreground">
                      {access?.stores.find((s) => s.id === r.store_id)?.store_name}
                    </span>
                  )}
                </span>
                <span
                  className={`text-sm ${r.status === "completed" ? "text-green-700" : "text-amber-700"}`}
                >
                  {r.status === "completed" ? "Đã xong" : "Đang làm"}
                </span>
                <ChevronRight className="size-4 text-muted-foreground" />
              </button>
            </li>
          ))}
        </ul>
      )}
      <Link to="/checklist-ca" className={`${MORE} mt-1`}>
        Mở trang Checklist ca
      </Link>
      {open && <ShiftDetails id={open} onClose={() => setOpen(null)} />}
    </section>
  );
}

function PaySoFar({ month }: { month: string }) {
  const { access } = useAuth();
  const fetch = useServerFn(getMyPayMonth);
  const q = useQuery({
    queryKey: ["v1-payroll", "my-pay", access?.userId, month],
    queryFn: () => fetch({ data: { month } }),
    enabled: !!access,
    retry: false,
  });
  if (q.error) return <LoadError text={q.error.message} onRetry={() => void q.refetch()} />;
  const rows = q.data ?? [];
  const hours = rows.reduce((t, r) => t + r.hours, 0);
  return (
    <section className={CARD} aria-label="Lương của bạn">
      <h2 className="mb-1 flex items-center gap-2 font-semibold">
        <Wallet className="size-5" /> Lương của bạn tháng {Number(month.slice(5))}
      </h2>
      {q.isPending ? (
        <p className="text-sm text-muted-foreground">Đang tải…</p>
      ) : rows.length === 0 ? (
        <p className="text-sm">Chưa có lương để hiện. Hỏi quản lý nếu bạn đã đi làm tháng này.</p>
      ) : (
        <>
          <p className="text-3xl font-bold tabular-nums">
            {formatVnd(rows.reduce((t, r) => t + r.earned, 0))}
          </p>
          <p className="text-sm text-muted-foreground">
            Tạm tính đến hôm nay
            {hours > 0 ? ` · ${hours.toLocaleString("vi-VN")} giờ công` : ""}
          </p>
        </>
      )}
      <Link to="/bang-luong" className={MORE}>
        Xem chi tiết lương
      </Link>
    </section>
  );
}

/** Only shown while there is something left to learn. */
function TrainingLeft() {
  const { access } = useAuth();
  const { store } = useStore();
  const fetch = useServerFn(getOperationalProgress);
  const q = useQuery({
    queryKey: ["v1-progress", access?.userId, store],
    queryFn: () => fetch({ data: { store } }),
    enabled: !!access && !!store && store !== "all",
    retry: false,
  });
  const left = q.data ? q.data.assigned - q.data.learned : 0;
  if (left <= 0) return null;
  return (
    <Link
      to="/dao-tao"
      className="mb-4 flex min-h-12 items-center justify-between gap-3 rounded-xl border bg-card p-4 text-sm hover:bg-accent"
    >
      <span>
        Bạn còn <b>{left} bài đào tạo</b> chưa học
      </span>
      <ChevronRight className="size-4 text-muted-foreground" />
    </Link>
  );
}
