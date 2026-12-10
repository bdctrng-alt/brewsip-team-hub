import { createFileRoute, Link } from "@tanstack/react-router";
import { Users, ClipboardCheck, TriangleAlert, Trophy, ArrowRight, Inbox } from "lucide-react";
import { PageHeader } from "@/components/AppShell";
import { useStore } from "@/components/StoreContext";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { getOperationalProgress } from "@/lib/operations.functions";
import { getDashboard } from "@/lib/v1.functions";
import { Button } from "@/components/ui/button";
import { useAuth } from "@/components/AuthProvider";

export const Route = createFileRoute("/_authenticated/")({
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
  const stores = access?.stores ?? [];
  const { store } = useStore();
  const fetchDashboard = useServerFn(getDashboard);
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
  const storeName = stores.find((s) => s.id === store)?.store_name;
  return (
    <>
      <PageHeader
        title="Tổng quan"
        desc={storeName ? `Cửa hàng Brewsip ${storeName}` : "Toàn bộ chuỗi Brewsip Coffee"}
      />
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
              {metrics.isPending ? "…" : metrics.data ? metrics.data[s.key] : "—"}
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
                ? `${metrics.data.pending} biên bản đang chờ xử lý. Biên bản chờ duyệt không ảnh hưởng điểm vi phạm.`
                : "Đang tải số lượng biên bản…"}
            </p>
          </CardContent>
        </Card>
      </div>
    </>
  );
}
