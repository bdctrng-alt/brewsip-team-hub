import { createFileRoute } from "@tanstack/react-router";
import { z } from "zod";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { getPerformance } from "@/lib/performance.functions";
import { localDate, monthRange } from "@/lib/performance";
import { PageHeader } from "@/components/AppShell";
import { useStore } from "@/components/StoreContext";
import { RevenueBonus } from "@/components/RevenueBonus";
import { useAuth } from "@/components/AuthProvider";
import { can } from "@/lib/access";
import { Input } from "@/components/ui/input";
import { Button } from "@/components/ui/button";
import { Ratio, MetricCards, EmployeeSelect, violationText } from "@/components/PerformanceUI";
import { BonusTab } from "@/components/BonusSheet";
import { ShiftRevenueTab } from "@/components/ShiftRevenue";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";

export const Route = createFileRoute("/_authenticated/kpi-thuong")({
  validateSearch: z.object({
    month: z.string().default("").catch(""),
    from: z.string().default("").catch(""),
    to: z.string().default("").catch(""),
    employee: z.string().default("").catch(""),
    page: z.number().default(1).catch(1),
    tab: z.enum(["muc-tieu", "bang-thuong", "doanh-thu-ca"]).default("muc-tieu").catch("muc-tieu"),
    kind: z.string().default("").catch(""),
    bonusEmployee: z.string().default("").catch(""),
  }),
  head: () => ({
    meta: [
      { title: "KPI & Thưởng — Brewsip Staff" },
      { name: "description", content: "KPI & Thưởng · Hệ thống quản lý nhân sự Brewsip Coffee" },
      { property: "og:title", content: "KPI & Thưởng — Brewsip Staff" },
      {
        property: "og:description",
        content: "KPI & Thưởng · Hệ thống quản lý nhân sự Brewsip Coffee",
      },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: Performance,
});

function Performance() {
  const { store } = useStore();
  const { access } = useAuth();
  const s = Route.useSearch();
  const navigate = Route.useNavigate();
  const month = /^\d{4}-(0[1-9]|1[0-2])$/.test(s.month) ? s.month : localDate().slice(0, 7);
  const range = monthRange(month);
  const fetch = useServerFn(getPerformance);
  const query = useQuery({
    queryKey: ["v1-performance", access?.userId, store, s, month],
    queryFn: () =>
      fetch({
        data: {
          ...(store !== "all" ? { store } : {}),
          ...(s.employee ? { employee: s.employee } : {}),
          from: s.from || range.from,
          to: s.to || range.to,
          page: Math.max(1, s.page),
        },
      }),
    enabled: !!access && !!store,
    retry: false,
  });
  return (
    <>
      <PageHeader title="KPI & Thưởng" desc="Mục tiêu doanh thu và tiền thưởng hằng tháng" />
      <Tabs
        value={s.tab}
        onValueChange={(v) => navigate({ search: (p) => ({ ...p, tab: v as typeof s.tab }) })}
      >
        <TabsList className="mb-4">
          <TabsTrigger value="muc-tieu">Mục tiêu doanh thu</TabsTrigger>
          {(access?.owner ||
            access?.storeRoles.some((r) => can(access, "colleagues.read", r.store_id))) && (
            <TabsTrigger value="doanh-thu-ca">Doanh thu ca</TabsTrigger>
          )}
          <TabsTrigger value="bang-thuong">Bảng thưởng tháng</TabsTrigger>
        </TabsList>
        <TabsContent value="doanh-thu-ca">
          <ShiftRevenueTab />
        </TabsContent>
        <TabsContent value="bang-thuong">
          <div className="mb-4 max-w-xs">
            <Input
              aria-label="Chọn tháng"
              type="month"
              value={month}
              onChange={(e) =>
                navigate({ search: (p) => ({ ...p, month: e.target.value, bonusEmployee: "" }) })
              }
            />
          </div>
          <BonusTab
            month={month}
            employee={s.bonusEmployee}
            kind={s.kind}
            onFilter={(f) =>
              navigate({
                search: (p) => ({
                  ...p,
                  ...(f.employee !== undefined ? { bonusEmployee: f.employee } : {}),
                  ...(f.kind !== undefined ? { kind: f.kind } : {}),
                }),
              })
            }
          />
        </TabsContent>
        <TabsContent value="muc-tieu">
          <div className="mb-4 max-w-xs">
            <Input
              aria-label="Tháng"
              type="month"
              value={month}
              onChange={(e) =>
                navigate({
                  search: (p) => ({ ...p, month: e.target.value, from: "", to: "", page: 1 }),
                })
              }
            />
          </div>
          <RevenueBonus month={month} store={store} />
          <h2 className="mb-1 text-lg font-semibold">Việc đã làm của từng người</h2>
          <p className="mb-3 text-sm text-muted-foreground">
            Chỉ để tham khảo. Tiền thưởng chính thức xem ở tab “Bảng thưởng tháng”.
          </p>
          <div className="mb-5 grid grid-cols-2 gap-2 sm:grid-cols-3 sm:gap-3 [&>:last-child]:col-span-2 sm:[&>:last-child]:col-span-1">
            <Input
              aria-label="Từ ngày"
              type="date"
              value={s.from || range.from}
              onChange={(e) =>
                navigate({ search: (p) => ({ ...p, from: e.target.value, page: 1 }) })
              }
            />
            <Input
              aria-label="Đến ngày"
              type="date"
              value={s.to || range.to}
              onChange={(e) => navigate({ search: (p) => ({ ...p, to: e.target.value, page: 1 }) })}
            />
            <EmployeeSelect
              label="Chọn nhân viên"
              value={s.employee}
              onChange={(v) => navigate({ search: (p) => ({ ...p, employee: v, page: 1 }) })}
            />
          </div>
          {query.isPending && <p role="status">Đang tải…</p>}
          {query.error && (
            <div role="alert">
              {query.error.message}
              <Button variant="outline" onClick={() => query.refetch()}>
                Thử lại
              </Button>
            </div>
          )}
          <section className="mb-5 grid gap-3 md:grid-cols-2" aria-label="KPI cửa hàng">
            {query.data?.stores.map((v) => (
              <article key={v.store_id} className="rounded-xl border bg-card p-4">
                <h2 className="font-semibold">
                  {access?.stores.find((t) => t.id === v.store_id)?.store_name ?? v.store_id}
                </h2>
                <p className="mt-2 text-sm">
                  Checklist ca đã xong: <Ratio done={v.completed_runs} total={v.runs} />
                </p>
                <p className="text-sm">
                  Bài đào tạo đã học xong:{" "}
                  <Ratio done={v.training_completed} total={v.training_assigned} />
                </p>
                <p className="text-sm">Vi phạm: {violationText(v.approved, v.points, v.pending)}</p>
              </article>
            ))}
          </section>
          <section className="space-y-3" aria-label="KPI nhân viên">
            {query.data?.rows.map((m) => (
              <article key={m.employee_id} className="rounded-xl border bg-card px-4 py-3">
                <h2 className="font-semibold sm:mb-3">{m.full_name}</h2>
                <MetricCards
                  m={m}
                  violations={{
                    employee: m.employee_id,
                    from: s.from || range.from,
                    to: s.to || range.to,
                  }}
                />
              </article>
            ))}
            {query.data && !query.data.rows.length && (
              <p className="rounded-xl border p-8 text-center text-muted-foreground">
                Chưa có nhân viên nào.
              </p>
            )}
          </section>
          <div className="mt-4 flex items-center justify-between gap-3">
            <Button
              variant="outline"
              disabled={s.page <= 1}
              onClick={() => navigate({ search: (p) => ({ ...p, page: Math.max(1, p.page - 1) }) })}
            >
              Trang trước
            </Button>
            <span className="text-center text-sm">
              Trang {s.page} · {query.data?.count ?? 0} nhân viên
            </span>
            <Button
              variant="outline"
              disabled={s.page * 25 >= (query.data?.count ?? 0)}
              onClick={() => navigate({ search: (p) => ({ ...p, page: p.page + 1 }) })}
            >
              Trang sau
            </Button>
          </div>
        </TabsContent>
      </Tabs>
    </>
  );
}
