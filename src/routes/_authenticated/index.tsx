import { z } from "zod";
import { getPerformance } from "@/lib/performance.functions";
import { localDate, monthRange, percentage } from "@/lib/performance";
import { PeriodPicker } from "@/components/PeriodPicker";
import { createFileRoute, Link } from "@tanstack/react-router";
import { ChevronRight } from "lucide-react";
import type { ReactNode } from "react";
import { PageHeader } from "@/components/AppShell";
import { useStore } from "@/components/StoreContext";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { getOperationalProgress } from "@/lib/operations.functions";
import { getDashboard, getMyPay } from "@/lib/v1.functions";
import { getMyShifts } from "@/lib/schedule.functions";
import { addDays, dayLabel } from "@/lib/schedule";
import { BirthdayNotice } from "@/components/BirthdayNotice";
import { ExtraShiftNotice } from "@/components/ExtraShiftNotice";
import { ViolationNotice } from "@/components/ViolationNotice";
import { PushPrompt } from "@/components/PushNotices";
import { NoPayNotice } from "@/components/NoPayNotice";
import { StoreComparison } from "@/components/StoreComparison";
import { MyKpiCard } from "@/components/MyKpiCard";
import { formatVnd } from "@/lib/raise";
import { Button } from "@/components/ui/button";
import { useAuth } from "@/components/AuthProvider";
import { StaffHome } from "@/components/StaffHome";
import { isFrontline } from "@/lib/access";

export const Route = createFileRoute("/_authenticated/")({
  validateSearch: z.object({
    from: z.string().default("").catch(""),
    to: z.string().default("").catch(""),
  }),
  head: () => ({
    meta: [
      { title: "Tổng quan — Brewsip Staff Management System" },
      { name: "description", content: "Tổng quan nhân sự đa cửa hàng của Brewsip Coffee" },
      { property: "og:title", content: "Tổng quan — Brewsip Staff Management System" },
      { property: "og:description", content: "Tổng quan nhân sự đa cửa hàng của Brewsip Coffee" },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: Dashboard,
});

const percentText = (done: number, total: number) => {
  const p = percentage(done, total);
  return p === null ? "" : `${p}%`;
};

function StatTile({
  to,
  label,
  value,
  note = "",
  alert = false,
}: {
  to: "/vi-pham" | "/checklist-ca" | "/dao-tao" | "/nhan-su";
  label: string;
  value: ReactNode;
  note?: string;
  alert?: boolean;
}) {
  return (
    <Link
      to={to}
      className="flex min-h-24 flex-col rounded-xl border bg-card p-3 transition-colors hover:border-primary/40 sm:p-4"
    >
      <span className="text-sm text-muted-foreground">{label}</span>
      <span className="mt-auto flex flex-wrap items-baseline gap-x-2">
        <span className={`text-2xl font-bold tabular-nums ${alert ? "text-amber-700" : ""}`}>
          {value}
        </span>
        {note && <span className="text-sm text-muted-foreground">{note}</span>}
      </span>
    </Link>
  );
}

function Dashboard() {
  const { access } = useAuth();
  return isFrontline(access) ? <StaffHome /> : <StoreDashboard />;
}

function StoreDashboard() {
  const { access } = useAuth();
  const search = Route.useSearch();
  const navigate = Route.useNavigate();
  const range = monthRange(localDate().slice(0, 7));
  const fetchPerformance = useServerFn(getPerformance);
  const stores = access?.stores ?? [];
  const { store } = useStore();
  const fetchDashboard = useServerFn(getDashboard);
  const fetchMyPay = useServerFn(getMyPay);
  const myPay = useQuery({
    queryKey: ["v1-my-pay", access?.userId],
    queryFn: () => fetchMyPay(),
    enabled: !!access,
    retry: false,
  });
  // Owner, Partner and Operating Partner get no row in Xếp lịch: no empty card for them (Owner 2026-12-29).
  const scheduled = !access?.owner && !!access?.storeRoles.some((r) => r.role === "manager");
  const fetchMyShifts = useServerFn(getMyShifts);
  const todayDate = localDate();
  const myShifts = useQuery({
    queryKey: ["v1-my-shifts", access?.userId, todayDate],
    queryFn: () => fetchMyShifts({ data: { from: todayDate, to: addDays(todayDate, 13) } }),
    enabled: !!access,
    retry: false,
  });
  const metrics = useQuery({
    queryKey: ["v1-dashboard", access?.userId, store],
    queryFn: () => fetchDashboard({ data: store === "all" ? {} : { store } }),
    enabled: !!access && !!store,
    retry: false,
  });
  const fetchProgress = useServerFn(getOperationalProgress);
  const progress = useQuery({
    queryKey: ["v1-progress", access?.userId, store],
    queryFn: () => fetchProgress({ data: store === "all" ? {} : { store } }),
    enabled: !!access && !!store,
    retry: false,
  });
  const overview = useQuery({
    queryKey: ["v1-performance", "overview", access?.userId, store, search],
    queryFn: () =>
      fetchPerformance({
        data: {
          ...(store !== "all" ? { store } : {}),
          from: search.from || range.from,
          to: search.to || range.to,
          page: 1,
        },
      }),
    enabled: !!access && !!store,
    retry: false,
  });
  const totals = overview.data?.stores.reduce(
    (n, v) => ({
      active: n.active + v.active_employees,
      pending: n.pending + v.pending,
      historical: n.historical + v.training_historical_completed,
      approved: n.approved + v.approved,
      points: n.points + v.points,
      runs: n.runs + v.runs,
      done: n.done + v.completed_runs,
      today: n.today + v.today_runs,
      todayDone: n.todayDone + v.today_done,
      training: n.training + v.training_assigned,
      learned: n.learned + v.training_completed,
    }),
    {
      active: 0,
      pending: 0,
      historical: 0,
      approved: 0,
      points: 0,
      runs: 0,
      done: 0,
      today: 0,
      todayDone: 0,
      training: 0,
      learned: 0,
    },
  );
  const storeName = stores.find((s) => s.id === store)?.store_name;
  const multiStore = (overview.data?.stores.length ?? 0) > 1;
  return (
    <>
      <PageHeader
        title="Tổng quan"
        desc={storeName ? `Cửa hàng Brewsip ${storeName}` : "Toàn bộ chuỗi Brewsip Coffee"}
      />
      <BirthdayNotice />
      <PushPrompt />
      <NoPayNotice />
      <StoreComparison />
      {!!myPay.data?.length && (
        <section className="mb-5 rounded-xl border bg-card p-5" aria-label="Lương của bạn">
          <h2 className="mb-2 font-semibold">Lương của bạn</h2>
          <ul className="space-y-1 text-sm">
            {myPay.data.map((p) => (
              <li key={p.employee_id}>
                {stores.find((s) => s.id === p.store_id)?.store_name ?? "Cửa hàng"}:{" "}
                {p.base_salary ? `lương cơ bản ${formatVnd(p.base_salary)}` : ""}
                {p.base_salary && p.hourly_rate ? " · " : ""}
                {p.hourly_rate ? `${formatVnd(p.hourly_rate)}/giờ` : ""}
                {!p.base_salary && !p.hourly_rate ? "chưa nhập" : ""}
              </li>
            ))}
          </ul>
        </section>
      )}
      <ViolationNotice />
      <MyKpiCard />
      <ExtraShiftNotice shifts={(myShifts.data ?? []).filter((x) => x.extra && !x.seen)} />
      {myShifts.data && (myShifts.data.length > 0 || scheduled) && (
        <section className="mb-5 rounded-xl border bg-card p-5" aria-label="Lịch làm của bạn">
          <div className="mb-2 flex items-center justify-between gap-2">
            <h2 className="font-semibold">Lịch làm của bạn (2 tuần tới)</h2>
            <Link to="/lich-lam" className="text-sm text-primary underline">
              Đăng ký ca / xem lịch
            </Link>
          </div>
          {myShifts.data.length === 0 ? (
            <p className="text-sm text-muted-foreground">Chưa có ca nào được công bố cho bạn.</p>
          ) : (
            <ul className="space-y-1 text-sm">
              {myShifts.data.map((x) => (
                <li key={`${x.date}-${x.shift_name}-${x.store_id}`}>
                  <b>{x.date === todayDate ? "Hôm nay" : dayLabel(x.date)}</b>: {x.shift_name}{" "}
                  {x.start}–{x.end}
                  {x.extra && <span className="text-amber-700"> · ca xếp thêm</span>}
                  {x.leave_reason && <span className="text-violet-700"> · nghỉ phép</span>}
                  {stores.length > 1 ? ` · ${x.store_name}` : ""}
                </li>
              ))}
            </ul>
          )}
        </section>
      )}
      <div className="mb-4 space-y-2">
        <h2 className="font-semibold">Tình hình cửa hàng</h2>
        <PeriodPicker
          quick
          today={todayDate}
          value={{ from: search.from || range.from, to: search.to || range.to }}
          onChange={(r) => void navigate({ search: r, resetScroll: false })}
        />
      </div>
      {/* Each figure once, and each one opens the page behind it. */}
      <section className="mb-5 grid grid-cols-2 gap-2 sm:gap-3 lg:grid-cols-3" aria-label="Tóm tắt">
        <StatTile
          to="/vi-pham"
          label="Vi phạm đã duyệt"
          value={totals?.approved ?? "—"}
          note={totals ? `trừ ${totals.points} điểm` : ""}
        />
        <StatTile
          to="/vi-pham"
          label="Biên bản chờ duyệt"
          value={totals?.pending ?? "—"}
          alert={!!totals?.pending}
        />
        <StatTile
          to="/checklist-ca"
          label="Checklist hôm nay đã xong"
          value={totals ? `${totals.todayDone}/${totals.today}` : "—"}
          note={totals ? percentText(totals.todayDone, totals.today) : ""}
        />
        <StatTile
          to="/checklist-ca"
          label="Checklist cả kỳ đã xong"
          value={totals ? `${totals.done}/${totals.runs}` : "—"}
          note={totals ? percentText(totals.done, totals.runs) : ""}
        />
        <StatTile
          to="/dao-tao"
          label="Bài đào tạo đã học xong"
          value={totals ? `${totals.learned}/${totals.training}` : "—"}
          note={totals ? percentText(totals.learned, totals.training) : ""}
        />
        <StatTile
          to="/nhan-su"
          label="Tổng số nhân viên"
          value={metrics.isPending ? "…" : (metrics.data?.employees ?? "—")}
        />
      </section>
      {overview.error && (
        <div role="alert" className="mb-4 rounded-lg border p-4">
          {overview.error.message}
          <Button variant="outline" onClick={() => overview.refetch()}>
            Thử lại
          </Button>
        </div>
      )}
      {multiStore && !access?.owner && (
        <section className="mb-5 rounded-xl border bg-card p-5" aria-label="Vi phạm theo cửa hàng">
          <h2 className="mb-3 font-semibold">Vi phạm theo cửa hàng</h2>
          {overview.data?.stores.map((v) => (
            <p key={v.store_id} className="border-b py-2 text-sm">
              {stores.find((t) => t.id === v.store_id)?.store_name ?? v.store_id}: {v.approved} biên
              bản đã duyệt · {v.points} điểm trừ
            </p>
          ))}
        </section>
      )}
      <section
        className="mb-5 rounded-xl border bg-card p-5"
        aria-label="Ai đang có biên bản vi phạm"
      >
        <h2 className="mb-1 font-semibold">Ai đang có biên bản vi phạm</h2>
        {overview.data?.watchlist?.map((v) => (
          <Link
            key={v.employee_id}
            to="/vi-pham"
            search={{
              tab: "records",
              status: "",
              employee: v.employee_id,
              from: search.from || range.from,
              to: search.to || range.to,
              page: 1,
              id: "",
            }}
            className="flex min-h-12 items-center gap-3 border-t py-2 text-sm first-of-type:border-0 hover:bg-accent"
          >
            <span className="min-w-0 flex-1 font-medium">{v.full_name}</span>
            <span className="shrink-0 text-right">
              {v.pending > 0 && <span className="block text-amber-700">{v.pending} chờ duyệt</span>}
              {v.approved > 0 && (
                <span className="block text-red-700">
                  {v.approved} đã duyệt, trừ {v.points} điểm
                </span>
              )}
            </span>
            <ChevronRight aria-hidden className="size-4 shrink-0 text-muted-foreground" />
          </Link>
        ))}
        {overview.data && !overview.data.watchlist?.length && (
          <p className="text-sm text-muted-foreground">
            Không ai có biên bản vi phạm trong thời gian này.
          </p>
        )}
      </section>
      {metrics.error && (
        <div role="alert" className="mb-4 rounded-lg border p-4">
          <p>{metrics.error.message}</p>
          <Button
            variant="outline"
            onClick={() => {
              void metrics.refetch();
            }}
          >
            Thử lại
          </Button>
        </div>
      )}
      {(progress.error || !!progress.data?.assigned) && (
        <Link
          to="/dao-tao"
          aria-label="Đào tạo của bạn"
          className="flex min-h-12 items-center justify-between gap-3 rounded-xl border bg-card p-4 text-sm hover:bg-accent"
        >
          <span>
            {progress.data
              ? `Bạn đã học xong ${progress.data.learned}/${progress.data.assigned} bài đào tạo`
              : progress.error?.message}
          </span>
          <ChevronRight aria-hidden className="size-4 shrink-0 text-muted-foreground" />
        </Link>
      )}
    </>
  );
}
