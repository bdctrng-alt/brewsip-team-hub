import { useState } from "react";
import { Link, useNavigate } from "@tanstack/react-router";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import {
  CalendarDays,
  ChevronRight,
  ClipboardCheck,
  HandHeart,
  Package,
  QrCode,
  Wallet,
} from "lucide-react";
import { getMyAttendance } from "@/lib/attendance.functions";
import { vnTime } from "@/lib/attendance";
import { isOpen, SLOTS, staffLists } from "@/lib/checklist";
import { getOperationalProgress } from "@/lib/operations.functions";
import { getMyPayMonth } from "@/lib/payroll.functions";
import { localDate } from "@/lib/performance";
import { formatVnd } from "@/lib/raise";
import { addDays, dayLabel } from "@/lib/schedule";
import { getMyShifts } from "@/lib/schedule.functions";
import { nextPunch, todayLines, type TodayLine } from "@/lib/staff-home";
import { PageHeader } from "@/components/AppShell";
import { ApprovalInbox } from "@/components/ApprovalInbox";
import { useAuth } from "@/components/AuthProvider";
import { BirthdayNotice } from "@/components/BirthdayNotice";
import { useChecklistDay } from "@/components/ChecklistDay";
import { ExtraShiftNotice } from "@/components/ExtraShiftNotice";
import { LoadError } from "@/components/LoadError";
import { MyKpiCard } from "@/components/MyKpiCard";
import { MyShiftBonusCard } from "@/components/MyShiftBonusCard";
import { PushPrompt } from "@/components/PushNotices";
import { RegisterReminder } from "@/components/RegisterReminder";
import { RequestsNotice } from "@/components/ShiftRequests";
import { MorningReminder } from "@/components/StockMorning";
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
      <BirthdayNotice />
      <PushPrompt />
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
      <MorningReminder store={store} />
      <TodayChecklists />
      <Link
        to="/kho"
        className="mb-4 flex min-h-14 items-center gap-2 rounded-xl border bg-card p-4 font-semibold"
      >
        <Package className="size-5" /> Kho hàng
        <span className="text-sm font-normal text-muted-foreground">nhập, xuất, đồ vừa làm</span>
        <ChevronRight className="ml-auto size-5" />
      </Link>
      <Link
        to="/vi-pham"
        search={{ tab: "loi-khach", status: "", employee: "", from: "", to: "", page: 1, id: "" }}
        className="mb-4 flex min-h-14 items-center gap-3 rounded-xl border bg-card p-4"
      >
        <HandHeart className="size-5 shrink-0" />
        <span>
          <span className="block font-semibold">Lỡ làm sai món, thiếu topping?</span>
          <span className="block text-sm text-muted-foreground">
            Tự báo ngay, 2 lần đầu trong tháng không trừ điểm
          </span>
        </span>
        <ChevronRight className="ml-auto size-5 shrink-0" />
      </Link>
      <PaySoFar month={today.slice(0, 7)} />
      <MyShiftBonusCard />
      <MyKpiCard compact />
      <TrainingLeft />
    </>
  );
}

function TodayChecklists() {
  const { access } = useAuth();
  const { store } = useStore();
  // "Tất cả cửa hàng" is no single counter: show each store the person works at.
  const stores =
    store === "all" ? (access?.stores ?? []) : (access?.stores ?? []).filter((s) => s.id === store);
  return (
    <section className={CARD} aria-label="Checklist hôm nay">
      <h2 className="mb-2 flex items-center gap-2 font-semibold">
        <ClipboardCheck className="size-5" /> Checklist hôm nay
      </h2>
      {stores.map((s) => (
        <StoreChecklist key={s.id} store={s.id} name={stores.length > 1 ? s.store_name : ""} />
      ))}
      <Link to="/checklist-ca" className={`${MORE} mt-1`}>
        Mở checklist
      </Link>
    </section>
  );
}

function StoreChecklist({ store, name }: { store: string; name: string }) {
  const q = useChecklistDay(store);
  if (q.error) return <LoadError text={q.error.message} onRetry={() => void q.refetch()} />;
  if (q.isPending) return <p className="text-sm text-muted-foreground">Đang tải…</p>;
  const l = staffLists(q.data);
  const left = l.own.filter(isOpen).length;
  return (
    <div className="mb-2 space-y-1 text-sm">
      {name && <h3 className="font-medium text-muted-foreground">{name}</h3>}
      {l.own.length > 0 ? (
        <p>
          {l.slots.map((x) => SLOTS[x]).join(" + ")}:{" "}
          {left ? (
            <b className="text-amber-700">
              còn {left} trong {l.own.length} việc
            </b>
          ) : (
            <b className="text-green-700">đã xong hết</b>
          )}
        </p>
      ) : (
        <p>Ca này không có việc nào trong checklist.</p>
      )}
      {l.backlog.length > 0 && (
        <p className="text-amber-700">Ca trước để lại {l.backlog.length} việc chưa xong</p>
      )}
      {l.ahead.length > 0 && <p>Có {l.ahead.length} việc của ca sau làm trước được</p>}
    </div>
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
