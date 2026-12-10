import { createFileRoute } from "@tanstack/react-router";
import { Store, ShieldCheck } from "lucide-react";
import { PageHeader } from "@/components/AppShell";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { ROLES } from "@/lib/nav";
import { useAuth } from "@/components/AuthProvider";

export const Route = createFileRoute("/_authenticated/cai-dat")({
  head: () => ({
    meta: [
      { title: "Cài đặt — Brewsip Staff" },
      { name: "description", content: "Cửa hàng, vai trò và phân quyền Brewsip Staff" },
      { property: "og:title", content: "Cài đặt — Brewsip Staff" },
      { property: "og:description", content: "Cửa hàng, vai trò và phân quyền Brewsip Staff" },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: Settings,
});

function Settings() {
  const { access } = useAuth();
  const stores = access?.stores ?? [];
  return (
    <>
      <PageHeader title="Cài đặt" desc="Cửa hàng, vai trò và phân quyền" />
      <div className="grid gap-4 lg:grid-cols-2">
        <Card>
          <CardHeader>
            <CardTitle className="flex items-center gap-2 text-base">
              <Store className="size-4 text-primary" />
              Cửa hàng
            </CardTitle>
          </CardHeader>
          <CardContent className="space-y-2">
            {stores.map((s) => (
              <div
                key={s.id}
                className="flex items-center justify-between rounded-lg border px-3 py-2.5 text-sm"
              >
                <span className="font-medium">Brewsip {s.store_name}</span>
                <span className="text-xs text-muted-foreground">Đang hoạt động</span>
              </div>
            ))}
            <p className="pt-1 text-xs text-muted-foreground">
              Có thể thêm cửa hàng mới khi mở rộng chuỗi.
            </p>
          </CardContent>
        </Card>
        <Card>
          <CardHeader>
            <CardTitle className="flex items-center gap-2 text-base">
              <ShieldCheck className="size-4 text-primary" />
              Vai trò
            </CardTitle>
          </CardHeader>
          <CardContent className="space-y-2">
            {ROLES.map((r) => (
              <div key={r.key} className="rounded-lg border px-3 py-2.5">
                <div className="text-sm font-medium">{r.label}</div>
                <div className="text-xs text-muted-foreground">{r.desc}</div>
              </div>
            ))}
          </CardContent>
        </Card>
      </div>
    </>
  );
}
