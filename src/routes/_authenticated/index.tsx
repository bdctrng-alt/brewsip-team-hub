import { createFileRoute, Link } from "@tanstack/react-router";
import { Users, ClipboardCheck, TriangleAlert, Trophy, ArrowRight, Inbox } from "lucide-react";
import { PageHeader } from "@/components/AppShell";
import { useStore } from "@/components/StoreContext";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { STORES } from "@/lib/nav";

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
  { label: "Nhân sự đang làm", icon: Users, url: "/nhan-su" },
  { label: "Checklist hôm nay", icon: ClipboardCheck, url: "/checklist-ca" },
  { label: "Vi phạm chờ xử lý", icon: TriangleAlert, url: "/vi-pham" },
  { label: "KPI trung bình tháng", icon: Trophy, url: "/kpi-thuong" },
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
  const { store } = useStore();
  const storeName = STORES.find((s) => s.id === store)?.name;
  return (
    <>
      <PageHeader
        title="Tổng quan"
        desc={storeName ? `Cửa hàng Brewsip ${storeName}` : "Toàn bộ chuỗi Brewsip Coffee"}
      />
      <div className="grid grid-cols-2 gap-3 lg:grid-cols-4 lg:gap-4">
        {STATS.map((s) => (
          <Link key={s.label} to={s.url} className="group rounded-xl border bg-card p-4 transition-colors hover:border-primary/40">
            <div className="flex items-center justify-between">
              <span className="text-xs font-medium text-muted-foreground sm:text-sm">{s.label}</span>
              <s.icon className="size-4 shrink-0 text-primary" />
            </div>
            <div className="mt-3 text-2xl font-bold sm:text-3xl">—</div>
            <div className="mt-1 text-xs text-muted-foreground">Chưa có dữ liệu</div>
          </Link>
        ))}
      </div>

      <div className="mt-6 grid gap-4 lg:grid-cols-3">
        <Card className="lg:col-span-2">
          <CardHeader><CardTitle className="text-base">Hoạt động gần đây</CardTitle></CardHeader>
          <CardContent><Empty text="Các thay đổi quan trọng sẽ được ghi lại tại đây." /></CardContent>
        </Card>
        <Card>
          <CardHeader><CardTitle className="text-base">Cửa hàng</CardTitle></CardHeader>
          <CardContent className="space-y-2">
            {STORES.map((s) => (
              <div key={s.id} className="flex items-center justify-between rounded-lg bg-muted px-3 py-2.5 text-sm">
                <span className="font-medium">{s.name}</span>
                <span className="text-xs text-muted-foreground">— nhân sự</span>
              </div>
            ))}
          </CardContent>
        </Card>
        <Card className="lg:col-span-3">
          <CardHeader className="flex-row items-center justify-between">
            <CardTitle className="text-base">Việc cần duyệt</CardTitle>
            <Link to="/vi-pham" className="inline-flex items-center gap-1 text-xs font-medium text-primary">
              Xem tất cả <ArrowRight className="size-3" />
            </Link>
          </CardHeader>
          <CardContent><Empty text="Không có biên bản, giải trình hay đề xuất nào đang chờ duyệt." /></CardContent>
        </Card>
      </div>
    </>
  );
}
