import { createFileRoute } from "@tanstack/react-router";
import { useEffect, useRef, useState } from "react";
import { z } from "zod";
import { useQuery } from "@tanstack/react-query";
import { Plus } from "lucide-react";
import { useServerFn } from "@tanstack/react-start";
import { approveViolations, listViolations } from "@/lib/performance.functions";
import { canManageRule, type Rule } from "@/lib/performance";
import { can } from "@/lib/access";
import { PageHeader } from "@/components/AppShell";
import { BulkApprove } from "@/components/BulkApprove";
import { CustomerMistakes } from "@/components/CustomerMistakes";
import { ViolationNotice } from "@/components/ViolationNotice";
import { useAuth } from "@/components/AuthProvider";
import { PickStoreNotice, useStore } from "@/components/StoreContext";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Tabs, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { ReportForm } from "@/components/ReportForm";
import { RuleForm, ViolationDetail, RuleHistory } from "@/components/ViolationForms";
import { ViolationCard, statusLabels } from "@/components/ViolationCard";
import { formatDay } from "@/lib/employee-labels";

export const Route = createFileRoute("/_authenticated/vi-pham")({
  validateSearch: z.object({
    tab: z.string().default("records").catch("records"),
    status: z.string().default("").catch(""),
    employee: z.string().default("").catch(""),
    from: z.string().default("").catch(""),
    to: z.string().default("").catch(""),
    page: z.number().default(1).catch(1),
    /** Opens one violation directly (links from the "biên bản mới" banner). */
    id: z.string().default("").catch(""),
  }),
  head: () => ({
    meta: [
      { title: "Vi phạm — Brewsip Staff" },
      { name: "description", content: "Vi phạm · Hệ thống quản lý nhân sự Brewsip Coffee" },
      { property: "og:title", content: "Vi phạm — Brewsip Staff" },
      { property: "og:description", content: "Vi phạm · Hệ thống quản lý nhân sự Brewsip Coffee" },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: Violations,
});

function Violations() {
  const { access } = useAuth();
  const { store } = useStore();
  const search = Route.useSearch();
  const navigate = Route.useNavigate();
  const onRules = search.tab === "rules";
  const onMistakes = search.tab === "loi-khach";
  const [form, setForm] = useState<"rule" | "report" | "mistake" | null>(null);
  const [editing, setEditing] = useState<Rule>();
  const [detail, setDetail] = useState(search.id);
  useEffect(() => {
    if (search.id) {
      setDetail(search.id);
      setForm(null);
    }
  }, [search.id]);
  const [history, setHistory] = useState("");
  // On a phone the panel sits below the whole list: bring it into view when something opens in it.
  const panel = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (
      ((form && form !== "mistake") || detail || history) &&
      !window.matchMedia?.("(min-width: 1280px)").matches
    )
      panel.current?.scrollIntoView?.({ behavior: "smooth", block: "start" });
  }, [form, detail, history]);
  const fetch = useServerFn(listViolations);
  const query = useQuery({
    queryKey: ["v1-violations", access?.userId, store, search],
    queryFn: () =>
      fetch({
        data: {
          ...(store !== "all" ? { store } : {}),
          ...(search.employee ? { employee: search.employee } : {}),
          ...(["pending", "approved", "rejected"].includes(search.status)
            ? { status: search.status as "pending" | "approved" | "rejected" }
            : {}),
          ...(search.from ? { from: search.from } : {}),
          ...(search.to ? { to: search.to } : {}),
          page: Math.max(1, search.page),
        },
      }),
    enabled: !!access && !!store,
    retry: false,
  });
  const employees = query.data?.employees ?? [];
  const ownIds = employees.filter((e) => e.own).map((e) => e.id);
  const approveMany = useServerFn(approveViolations);
  // Same people as the "Duyệt" button inside a report: never your own report or a report about you.
  const approvable = (query.data?.records ?? []).filter(
    (r) =>
      r.status === "pending" &&
      can(access, "violations.approve", r.store_id) &&
      (access?.owner || (r.reported_by !== access?.userId && !ownIds.includes(r.employee_id))),
  );
  return (
    <>
      <PageHeader
        title="Vi phạm"
        desc="Ghi lỗi, nhân viên giải thích, quản lý duyệt"
        // One button, for the open tab: writing a report, or adding a rule to the list.
        action={
          onMistakes
            ? store !== "all" &&
              form !== "mistake" && (
                <Button onClick={() => setForm("mistake")}>
                  <Plus /> {can(access, "violations.report", store) ? "Ghi lỗi" : "Tự báo lỗi"}
                </Button>
              )
            : onRules
              ? canManageRule(access, store === "all" ? null : store) && (
                  <Button
                    onClick={() => {
                      setEditing(undefined);
                      setForm("rule");
                    }}
                  >
                    <Plus /> Thêm lỗi
                  </Button>
                )
              : store !== "all" &&
                can(access, "violations.report", store) && (
                  <Button onClick={() => setForm("report")}>
                    <Plus /> Lập biên bản
                  </Button>
                )
        }
      />
      <ViolationNotice />
      <Tabs
        value={onMistakes ? "loi-khach" : onRules ? "rules" : "records"}
        onValueChange={(tab) => {
          // What is open beside the list belongs to the tab being left.
          setForm(null);
          setDetail("");
          setHistory("");
          navigate({ search: (p) => ({ ...p, tab, id: "" }) });
        }}
      >
        <TabsList className="mb-4">
          <TabsTrigger value="records">Biên bản</TabsTrigger>
          <TabsTrigger value="loi-khach">Lỗi với khách</TabsTrigger>
          <TabsTrigger value="rules">
            {/* Three tabs only fit a phone with the short name. */}
            <span className="sm:hidden">Điểm trừ</span>
            <span className="hidden sm:inline">Danh sách lỗi và điểm trừ</span>
          </TabsTrigger>
        </TabsList>
      </Tabs>
      {onMistakes && (
        <>
          <PickStoreNotice what="xem lỗi với khách" />
          <CustomerMistakes
            store={store}
            adding={form === "mistake"}
            onClose={() => setForm(null)}
            onOpen={(id) => {
              setForm(null);
              navigate({ search: (p) => ({ ...p, tab: "records", id }) });
            }}
          />
        </>
      )}
      {!onRules && !onMistakes && (
        <>
          <PickStoreNotice what="lập biên bản vi phạm" />
          <div className="mb-4 grid grid-cols-2 items-end gap-2 sm:grid-cols-4">
            <select
              aria-label="Lọc trạng thái"
              className="h-10 w-full min-w-0 rounded-md border bg-background px-2 text-base sm:text-sm"
              value={search.status}
              onChange={(e) =>
                navigate({ search: (p) => ({ ...p, status: e.target.value, page: 1 }) })
              }
            >
              <option value="">Tất cả</option>
              {Object.entries(statusLabels).map(([k, v]) => (
                <option key={k} value={k}>
                  {v}
                </option>
              ))}
            </select>
            <select
              aria-label="Lọc nhân viên"
              className="h-10 w-full min-w-0 rounded-md border bg-background px-2 text-base sm:text-sm"
              value={search.employee}
              onChange={(e) =>
                navigate({ search: (p) => ({ ...p, employee: e.target.value, page: 1 }) })
              }
            >
              <option value="">Tất cả nhân viên</option>
              {employees.map((e) => (
                <option key={e.id} value={e.id}>
                  {e.full_name}
                </option>
              ))}
            </select>
            <label className="min-w-0 text-xs text-muted-foreground">
              Từ ngày
              <Input
                aria-label="Vi phạm từ ngày"
                type="date"
                className="min-w-0 text-foreground"
                value={search.from}
                onChange={(e) =>
                  navigate({ search: (p) => ({ ...p, from: e.target.value, page: 1 }) })
                }
              />
            </label>
            <label className="min-w-0 text-xs text-muted-foreground">
              Đến ngày
              <Input
                aria-label="Vi phạm đến ngày"
                type="date"
                className="min-w-0 text-foreground"
                value={search.to}
                onChange={(e) =>
                  navigate({ search: (p) => ({ ...p, to: e.target.value, page: 1 }) })
                }
              />
            </label>
          </div>
        </>
      )}
      {!onMistakes && (
        <>
          <p className="mb-4 text-xs text-muted-foreground">
            Chỉ biên bản đã duyệt mới bị trừ điểm KPI (ảnh hưởng tiền thưởng). Không trừ lương.
          </p>
          {query.isPending && <p role="status">Đang tải vi phạm…</p>}
          {query.error && (
            <div role="alert">
              {query.error.message}
              <Button variant="outline" onClick={() => query.refetch()}>
                Thử lại
              </Button>
            </div>
          )}
          <div className="grid gap-4 xl:grid-cols-[minmax(0,1fr)_minmax(0,420px)]">
            <div className="space-y-3">
              {!onRules && (
                <BulkApprove
                  what="biên bản"
                  items={approvable.map((r) => ({
                    id: r.id,
                    text: (
                      <>
                        <b>{employees.find((e) => e.id === r.employee_id)?.full_name}</b> ·{" "}
                        {formatDay(r.incident_date)} · {r.rule_snapshot?.violation_name} ·{" "}
                        <b>trừ {r.rule_snapshot?.point_deduction} điểm</b>
                        <span className="block text-muted-foreground">{r.description}</span>
                        {r.employee_explanation && (
                          <span className="block">
                            Nhân viên giải thích: “{r.employee_explanation}”
                          </span>
                        )}
                      </>
                    ),
                  }))}
                  run={(ids) =>
                    approveMany({
                      data: {
                        items: approvable
                          .filter((r) => ids.includes(r.id))
                          .map((r) => ({ id: r.id, expected_updated_at: r.updated_at })),
                      },
                    })
                  }
                  keys={["v1-violations", "v1-violation", "v1-performance", "v1-inbox"]}
                />
              )}
              {onRules
                ? query.data?.rules.map((r) => (
                    <article key={r.id} className="rounded-xl border bg-card p-4">
                      <h2 className="font-medium">{r.violation_name}</h2>
                      <p className="text-sm text-muted-foreground">
                        Trừ {r.point_deduction} điểm · mức {r.severity}
                        {r.category ? ` · ${r.category}` : ""} ·{" "}
                        {r.active ? "Đang dùng" : "Ngừng dùng"} ·{" "}
                        {r.store_id ? "Riêng cửa hàng này" : "Mọi cửa hàng"}
                      </p>
                      {canManageRule(access, r.store_id) && (
                        <Button size="sm" variant="ghost" onClick={() => setHistory(r.id)}>
                          Các lần sửa
                        </Button>
                      )}
                      {canManageRule(access, r.store_id) && (
                        <Button
                          variant="outline"
                          size="sm"
                          className="mt-2"
                          onClick={() => {
                            setEditing(r);
                            setForm("rule");
                          }}
                        >
                          Sửa
                        </Button>
                      )}
                    </article>
                  ))
                : query.data?.records.map((r) => (
                    <div key={r.id} data-jump={r === approvable[0] ? "violation" : undefined}>
                      <ViolationCard
                        record={r}
                        name={
                          employees.find((e) => e.id === r.employee_id)?.full_name ??
                          "Nhân viên không còn ở cửa hàng này"
                        }
                        store={
                          store === "all"
                            ? access?.stores.find((s) => s.id === r.store_id)?.store_name
                            : undefined
                        }
                        selected={detail === r.id}
                        onOpen={() => {
                          setDetail(r.id);
                          setForm(null);
                        }}
                      />
                    </div>
                  ))}
              {query.data && (onRules ? !query.data.rules.length : !query.data.records.length) && (
                <p className="rounded-xl border p-8 text-center text-muted-foreground">
                  Không có gì để hiện.
                </p>
              )}
              {!onRules && (
                <div className="flex items-center gap-3">
                  <Button
                    variant="outline"
                    disabled={search.page <= 1}
                    onClick={() =>
                      navigate({ search: (p) => ({ ...p, page: Math.max(1, p.page - 1) }) })
                    }
                  >
                    Trang trước
                  </Button>
                  <span className="text-sm">
                    Trang {search.page} · {query.data?.count ?? 0} biên bản
                  </span>
                  <Button
                    variant="outline"
                    disabled={search.page * 20 >= (query.data?.count ?? 0)}
                    onClick={() => navigate({ search: (p) => ({ ...p, page: p.page + 1 }) })}
                  >
                    Trang sau
                  </Button>
                </div>
              )}
            </div>
            <div ref={panel} className="order-first scroll-mt-20 space-y-4 xl:order-none">
              {history && <RuleHistory key={history} id={history} />}
              {form && form !== "mistake" && (
                <Button variant="ghost" onClick={() => setForm(null)}>
                  Đóng
                </Button>
              )}
              {form === "rule" && (
                <RuleForm
                  key={editing?.id ?? store}
                  {...(editing ? { rule: editing } : {})}
                  store={store === "all" ? null : store}
                  onSaved={() => setForm(null)}
                />
              )}{" "}
              {form === "report" && (
                <ReportForm
                  store={store}
                  rules={query.data?.rules ?? []}
                  employees={employees}
                  reportable={query.data?.reportable ?? null}
                  onCustomerMistake={() => {
                    setForm("mistake");
                    navigate({ search: (p) => ({ ...p, tab: "loi-khach", id: "" }) });
                  }}
                  onSaved={(id) => {
                    setForm(null);
                    setDetail(id);
                  }}
                />
              )}
              {detail && (
                <ViolationDetail
                  key={detail}
                  id={detail}
                  ownIds={ownIds}
                  own={ownIds.includes(
                    query.data?.records.find((r) => r.id === detail)?.employee_id ?? "",
                  )}
                  name={
                    employees.find(
                      (e) => e.id === query.data?.records.find((r) => r.id === detail)?.employee_id,
                    )?.full_name
                  }
                  onClose={() => {
                    setDetail("");
                    if (search.id) navigate({ search: (p) => ({ ...p, id: "" }) });
                  }}
                />
              )}
            </div>
          </div>
        </>
      )}
    </>
  );
}
