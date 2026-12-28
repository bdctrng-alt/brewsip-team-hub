import { z } from "zod";
import { getPerformance } from "@/lib/performance.functions";
import { localDate, monthRange } from "@/lib/performance";
import { Ratio } from "@/components/PerformanceUI";
import { Input } from "@/components/ui/input";
import { createFileRoute, Link } from "@tanstack/react-router";
import { Users, ClipboardCheck, TriangleAlert, Trophy, Inbox } from "lucide-react";
import { PageHeader } from "@/components/AppShell";
import { useStore } from "@/components/StoreContext";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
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
import { ApprovalInbox } from "@/components/ApprovalInbox";
import { StoreComparison } from "@/components/StoreComparison";
import { MyKpiCard } from "@/components/MyKpiCard";
import { formatVnd } from "@/lib/raise";
import { Button } from "@/components/ui/button";
import { useAuth } from "@/components/AuthProvider";
import { StaffHome } from "@/components/StaffHome";
import { isFrontline } from "@/lib/access";
import { describeActivity } from "@/lib/activity-labels";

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

const STATS = [
  { label: "Nhân viên đang làm", icon: Users, url: "/nhan-su", key: "employees" },
  { label: "Số lượt checklist", icon: ClipboardCheck, url: "/checklist-ca", key: "runs" },
  { label: "Biên bản chờ duyệt", icon: TriangleAlert, url: "/vi-pham", key: "pending" },
  { label: "Bài đào tạo đang dùng", icon: Trophy, url: "/dao-tao", key: "materials" },
] as const;

function Empty({ text }: { text: string }) {
  return (
    <div className="flex flex-col items-center justify-center py-10 text-center text-sm text-muted-foreground">
      <Inbox className="mb-2 size-6" />
      {text}
    </div>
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
      <ApprovalInbox />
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
      {myShifts.data && (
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
      <p className="mb-2 text-sm text-muted-foreground">Chọn khoảng ngày muốn xem:</p>
      <div className="mb-4 grid gap-2 sm:grid-cols-2">
        <Input
          aria-label="Từ ngày"
          type="date"
          value={search.from || range.from}
          onChange={(e) => navigate({ search: (p) => ({ ...p, from: e.target.value }) })}
        />
        <Input
          aria-label="Đến ngày"
          type="date"
          value={search.to || range.to}
          onChange={(e) => navigate({ search: (p) => ({ ...p, to: e.target.value }) })}
        />
      </div>
      <section className="mb-5 grid gap-3 sm:grid-cols-3" aria-label="Tóm tắt">
        <Card>
          <CardContent className="pt-5">
            <p className="text-sm text-muted-foreground">Vi phạm đã duyệt</p>
            <p className="text-2xl font-bold">{totals?.approved ?? "—"}</p>
            <p className="text-sm">{totals?.points ?? "—"} điểm trừ</p>
          </CardContent>
        </Card>
        <Card>
          <CardContent className="pt-5">
            <p className="text-sm text-muted-foreground">Checklist hôm nay đã xong</p>
            {totals ? <Ratio done={totals.todayDone} total={totals.today} /> : <p>Đang tải…</p>}
          </CardContent>
        </Card>
        <Card>
          <CardContent className="pt-5">
            <p className="text-sm text-muted-foreground">Bài đào tạo cả cửa hàng đã học xong</p>
            {totals ? <Ratio done={totals.learned} total={totals.training} /> : <p>Đang tải…</p>}
          </CardContent>
        </Card>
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
        <h2 className="mb-3 font-semibold">Ai đang có biên bản vi phạm</h2>
        {overview.data?.watchlist?.map((v) => (
          <p key={v.employee_id} className="border-b py-2 text-sm">
            {v.full_name}
            {v.pending ? ` · ${v.pending} chờ duyệt` : ""}
            {v.approved ? ` · ${v.approved} đã duyệt (trừ ${v.points} điểm)` : ""}
          </p>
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
      <div className="grid grid-cols-2 gap-3 lg:grid-cols-4 lg:gap-4">
        {STATS.map((s) => (
          <Link
            key={s.label}
            to={s.url}
            className="group rounded-xl border bg-card p-4 transition-colors hover:border-primary/40"
          >
            <div className="flex items-center justify-between">
              <span className="text-xs font-medium text-muted-foreground sm:text-sm">
                {s.label}
              </span>
              <s.icon className="size-4 shrink-0 text-primary" />
            </div>
            <div className="mt-3 text-2xl font-bold sm:text-3xl">
              {s.key === "pending"
                ? (totals?.pending ?? "—")
                : s.key === "runs"
                  ? (totals?.runs ?? "—")
                  : metrics.isPending
                    ? "…"
                    : metrics.data
                      ? metrics.data[s.key]
                      : "—"}
            </div>
          </Link>
        ))}
      </div>

      <section className="mt-6 grid gap-4 lg:grid-cols-3" aria-label="Việc của bạn">
        <Card>
          <CardHeader>
            <CardTitle className="text-base">Đào tạo của bạn</CardTitle>
          </CardHeader>
          <CardContent>
            <p>
              {progress.data
                ? progress.data.assigned
                  ? `Bạn đã học xong ${progress.data.learned}/${progress.data.assigned} bài`
                  : "Bạn chưa có bài nào cần học."
                : progress.error
                  ? progress.error.message
                  : "Đang tải…"}
            </p>
            <Link to="/dao-tao" className="mt-2 inline-block text-sm text-primary">
              Mở trang Đào tạo
            </Link>
          </CardContent>
        </Card>
        {access?.owner && (
          <Card className="lg:col-span-2">
            <CardHeader>
              <CardTitle className="text-base">Thay đổi gần đây</CardTitle>
            </CardHeader>
            <CardContent>
              {metrics.data?.activity.length ? (
                <ul className="space-y-3">
                  {metrics.data.activity.map((a) => (
                    <li
                      key={a.id}
                      className="flex flex-wrap justify-between gap-2 border-b pb-2 text-sm"
                    >
                      <span>{describeActivity(a.action, a.table_name)}</span>
                      <time>{new Date(a.created_at).toLocaleString("vi-VN")}</time>
                    </li>
                  ))}
                </ul>
              ) : (
                <Empty text="Chưa có thay đổi nào." />
              )}
            </CardContent>
          </Card>
        )}
      </section>
    </>
  );
}
