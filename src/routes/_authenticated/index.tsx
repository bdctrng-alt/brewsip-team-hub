import { z } from "zod";
import { getPerformance } from "@/lib/performance.functions";
import { localDate, monthRange } from "@/lib/performance";
import { Ratio } from "@/components/PerformanceUI";
import { Input } from "@/components/ui/input";
import { createFileRoute, Link } from "@tanstack/react-router";
import { Users, ClipboardCheck, TriangleAlert, Trophy, ArrowRight, Inbox } from "lucide-react";
import { PageHeader } from "@/components/AppShell";
import { useStore } from "@/components/StoreContext";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { getOperationalProgress } from "@/lib/operations.functions";
import { getDashboard, getMyPay } from "@/lib/v1.functions";
import { getMyShifts } from "@/lib/schedule.functions";
import { addDays, dayLabel } from "@/lib/schedule";
import { ExtraShiftNotice } from "@/components/ExtraShiftNotice";
import { formatVnd } from "@/lib/raise";
import { Button } from "@/components/ui/button";
import { useAuth } from "@/components/AuthProvider";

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
  { label: "Nhân sự đang làm", icon: Users, url: "/nhan-su", key: "employees" },
  { label: "Phiên checklist", icon: ClipboardCheck, url: "/checklist-ca", key: "runs" },
  { label: "Vi phạm chờ xử lý", icon: TriangleAlert, url: "/vi-pham", key: "pending" },
  { label: "Tài liệu đã xuất bản", icon: Trophy, url: "/dao-tao", key: "materials" },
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
  return (
    <>
      <PageHeader
        title="Tổng quan"
        desc={storeName ? `Cửa hàng Brewsip ${storeName}` : "Toàn bộ chuỗi Brewsip Coffee"}
      />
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
          <p className="mt-1 text-xs text-muted-foreground">
            Chỉ bạn, Owner và người được Owner cấp quyền xem lương thấy thông tin này.
          </p>
        </section>
      )}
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
                  {stores.length > 1 ? ` · ${x.store_name}` : ""}
                </li>
              ))}
            </ul>
          )}
        </section>
      )}
      <div className="mb-4 grid gap-2 sm:grid-cols-2">
        <Input
          aria-label="Tổng quan từ ngày"
          type="date"
          value={search.from || range.from}
          onChange={(e) => navigate({ search: (p) => ({ ...p, from: e.target.value }) })}
        />
        <Input
          aria-label="Tổng quan đến ngày"
          type="date"
          value={search.to || range.to}
          onChange={(e) => navigate({ search: (p) => ({ ...p, to: e.target.value }) })}
        />
      </div>
      <section className="mb-5 grid gap-3 sm:grid-cols-3" aria-label="Tổng hợp theo kỳ">
        <Card>
          <CardContent className="pt-5">
            <p className="text-sm text-muted-foreground">Vi phạm đã duyệt trong kỳ</p>
            <p className="text-2xl font-bold">{totals?.approved ?? "—"}</p>
            <p className="text-sm">{totals?.points ?? "—"} điểm từ snapshot</p>
          </CardContent>
        </Card>
        <Card>
          <CardContent className="pt-5">
            <p className="text-sm text-muted-foreground">Checklist hôm nay</p>
            {totals ? <Ratio done={totals.todayDone} total={totals.today} /> : <p>Đang tải…</p>}
          </CardContent>
        </Card>
        <Card>
          <CardContent className="pt-5">
            <p className="text-sm text-muted-foreground">Đào tạo hiện hành và trong kỳ</p>
            {totals ? (
              <div>
                <Ratio done={totals.learned} total={totals.training} />
                <p>{totals.historical} phiên bản đã học trong kỳ</p>
              </div>
            ) : (
              <p>Đang tải…</p>
            )}
          </CardContent>
        </Card>
      </section>
      {overview.error && (
        <div role="alert" className="mb-4 rounded-lg border p-4">
          {overview.error.message}
          <Button variant="outline" onClick={() => overview.refetch()}>
            Thử lại số liệu kỳ
          </Button>
        </div>
      )}
      <section
        className="mb-5 rounded-xl border bg-card p-5"
        aria-label="Điểm vi phạm theo cửa hàng"
      >
        <h2 className="mb-3 font-semibold">Điểm vi phạm theo cửa hàng</h2>
        {overview.data?.stores.map((v) => (
          <p key={v.store_id} className="border-b py-2 text-sm">
            {stores.find((t) => t.id === v.store_id)?.store_name ?? v.store_id}: {v.points} điểm ·{" "}
            {v.approved} đã duyệt
          </p>
        ))}
      </section>
      <section className="mb-5 rounded-xl border bg-card p-5" aria-label="Nhân sự cần theo dõi">
        <h2 className="mb-3 font-semibold">Nhân sự có biên bản cần theo dõi</h2>
        <p className="mb-3 text-xs text-muted-foreground">
          Tối đa 20 hồ sơ có biên bản chờ hoặc đã duyệt trong kỳ; không suy đoán xếp loại KPI.
        </p>
        {overview.data?.watchlist?.map((v) => (
          <p key={v.employee_id} className="border-b py-2 text-sm">
            {v.full_name} · {v.pending} chờ · {v.approved} đã duyệt · {v.points} điểm
          </p>
        ))}
        {overview.data && !overview.data.watchlist?.length && (
          <p className="text-sm text-muted-foreground">
            Không có biên bản trong kỳ và phạm vi được phép xem.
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
            <div className="mt-1 text-xs text-muted-foreground">
              Trong phạm vi bạn được phép xem
            </div>
          </Link>
        ))}
      </div>

      <section className="mt-6 grid gap-4 sm:grid-cols-2" aria-label="Tiến độ vận hành">
        <Card>
          <CardHeader>
            <CardTitle className="text-base">Đào tạo của bạn</CardTitle>
          </CardHeader>
          <CardContent>
            <p>
              {progress.data
                ? `${progress.data.learned}/${progress.data.assigned} tài liệu hiện hành đã hoàn thành`
                : progress.error
                  ? progress.error.message
                  : "Đang tải tiến độ đào tạo…"}
            </p>
            <Link to="/dao-tao" className="mt-2 inline-block text-sm text-primary">
              Mở thư viện đào tạo
            </Link>
          </CardContent>
        </Card>
        <Card>
          <CardHeader>
            <CardTitle className="text-base">Checklist hôm nay</CardTitle>
          </CardHeader>
          <CardContent>
            <p>
              {progress.data
                ? `${progress.data.today_done}/${progress.data.today_runs} phiên chung đã hoàn thành`
                : progress.error
                  ? "Chưa tải được tiến độ checklist."
                  : "Đang tải tiến độ checklist…"}
            </p>
            <Link to="/checklist-ca" className="mt-2 inline-block text-sm text-primary">
              Mở checklist ca
            </Link>
          </CardContent>
        </Card>
      </section>
      <div className="mt-6 grid gap-4 lg:grid-cols-3">
        <Card className="lg:col-span-2">
          <CardHeader>
            <CardTitle className="text-base">Hoạt động gần đây</CardTitle>
          </CardHeader>
          <CardContent>
            {metrics.data?.activity.length ? (
              <ul className="space-y-3">
                {metrics.data.activity.map((a) => (
                  <li
                    key={a.id}
                    className="flex flex-wrap justify-between gap-2 border-b pb-2 text-sm"
                  >
                    <span>
                      {a.action} · {a.table_name}
                    </span>
                    <time>{new Date(a.created_at).toLocaleString("vi-VN")}</time>
                  </li>
                ))}
              </ul>
            ) : (
              <Empty
                text={
                  access?.owner
                    ? "Chưa có hoạt động trong lịch sử."
                    : "Nhật ký toàn hệ thống chỉ dành cho Owner."
                }
              />
            )}
          </CardContent>
        </Card>
        <Card>
          <CardHeader>
            <CardTitle className="text-base">Cửa hàng</CardTitle>
          </CardHeader>
          <CardContent className="space-y-2">
            {stores.map((s) => (
              <div
                key={s.id}
                className="flex items-center justify-between rounded-lg bg-muted px-3 py-2.5 text-sm"
              >
                <span className="font-medium">{s.store_name}</span>
                <span className="text-xs text-muted-foreground">Được cấp quyền</span>
              </div>
            ))}
          </CardContent>
        </Card>
        <Card className="lg:col-span-3">
          <CardHeader className="flex-row items-center justify-between">
            <CardTitle className="text-base">Việc cần duyệt</CardTitle>
            <Link
              to="/vi-pham"
              className="inline-flex items-center gap-1 text-xs font-medium text-primary"
            >
              Xem tất cả <ArrowRight className="size-3" />
            </Link>
          </CardHeader>
          <CardContent>
            <p className="text-sm text-muted-foreground">
              {metrics.data
                ? `${totals?.pending ?? metrics.data.pending} biên bản đang chờ xử lý. Biên bản chờ duyệt không ảnh hưởng điểm vi phạm.`
                : "Đang tải số lượng biên bản…"}
            </p>
          </CardContent>
        </Card>
      </div>
    </>
  );
}
