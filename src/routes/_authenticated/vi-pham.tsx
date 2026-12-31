import { createFileRoute } from "@tanstack/react-router";
import { useEffect, useRef, useState } from "react";
import { z } from "zod";
import { useQuery } from "@tanstack/react-query";
import { Plus } from "lucide-react";
import { useServerFn } from "@tanstack/react-start";
import { approveViolations, listViolations } from "@/lib/performance.functions";
import { canManageRule, localDate, type Rule } from "@/lib/performance";
import { can } from "@/lib/access";
import { PageHeader } from "@/components/AppShell";
import { BulkApprove } from "@/components/BulkApprove";
import { PeriodPicker } from "@/components/PeriodPicker";
import { ViolationNotice } from "@/components/ViolationNotice";
import { useAuth } from "@/components/AuthProvider";
import { PickStoreNotice, useStore } from "@/components/StoreContext";
import { Button } from "@/components/ui/button";
import { Tabs, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { ReportForm } from "@/components/ReportForm";
import { ShipFees } from "@/components/ShipFees";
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

/** The rules under their own headings, in the order the headings first appear. */
function byCategory(rules: Rule[]) {
  const groups = new Map<string, Rule[]>();
  for (const r of rules) {
    const k = r.category || "Lỗi khác";
    groups.set(k, [...(groups.get(k) ?? []), r]);
  }
  return [...groups];
}

function Violations() {
  const { access } = useAuth();
  const { store } = useStore();
  const search = Route.useSearch();
  const navigate = Route.useNavigate();
  const onRules = search.tab === "rules";
  const [form, setForm] = useState<"rule" | "report" | null>(null);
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
    if ((form || detail || history) && !window.matchMedia?.("(min-width: 1280px)").matches)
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
  // Owning up costs nothing any more, so its old price is not shown (Owner 2026-12-29).
  const rules = (query.data?.rules ?? []).filter((r) => r.customer_fault !== "self");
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
          onRules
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
        value={onRules ? "rules" : "records"}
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
          <TabsTrigger value="rules">Danh sách lỗi và điểm trừ</TabsTrigger>
        </TabsList>
      </Tabs>
      {!onRules && (
        <>
          <PickStoreNotice what="lập biên bản vi phạm" />
          <PeriodPicker
            today={localDate()}
            value={{ from: search.from, to: search.to }}
            onChange={(r) => navigate({ search: (p) => ({ ...p, ...r, page: 1 }) })}
          />
          <div className="mb-4 mt-2 grid max-w-2xl grid-cols-2 gap-2">
            <select
              aria-label="Lọc trạng thái"
              className="h-10 w-full min-w-0 rounded-md border bg-background px-2 text-base sm:text-sm"
              value={search.status}
              onChange={(e) =>
                navigate({ search: (p) => ({ ...p, status: e.target.value, page: 1 }) })
              }
            >
              <option value="">Mọi trạng thái</option>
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
          </div>
        </>
      )}
      <>
        <p className="mb-3 text-sm text-muted-foreground">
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
            {!onRules && !!store && (
              <ShipFees
                month={(search.from || localDate()).slice(0, 7)}
                store={store === "all" ? undefined : store}
              />
            )}
            {onRules
              ? byCategory(rules).map(([category, list]) => (
                  <section key={category} aria-label={category}>
                    <h2 className="mb-1 mt-3 text-sm font-semibold text-muted-foreground">
                      {category}
                    </h2>
                    <ul className="divide-y rounded-xl border bg-card">
                      {list.map((r) => (
                        <li key={r.id} className="flex min-h-14 items-center gap-3 px-4 py-2">
                          <div className={`min-w-0 flex-1 ${r.active ? "" : "opacity-60"}`}>
                            <h3 className="font-medium">{r.violation_name}</h3>
                            <p className="text-sm text-muted-foreground">
                              Mức {r.severity}
                              {r.active ? "" : " · Ngừng dùng"}
                              {r.store_id ? "" : " · Mọi cửa hàng"}
                            </p>
                          </div>
                          <span
                            className={`shrink-0 whitespace-nowrap text-sm font-semibold ${r.active ? "text-red-700" : "text-muted-foreground"}`}
                          >
                            Trừ {r.point_deduction} điểm
                          </span>
                          {canManageRule(access, r.store_id) && (
                            <div className="-mr-2 flex shrink-0 flex-col sm:flex-row">
                              <Button
                                size="sm"
                                variant="ghost"
                                className="px-2 text-primary"
                                aria-label={`Sửa ${r.violation_name}`}
                                onClick={() => {
                                  setEditing(r);
                                  setForm("rule");
                                }}
                              >
                                Sửa
                              </Button>
                              <Button
                                size="sm"
                                variant="ghost"
                                className="hidden px-2 sm:inline-flex"
                                aria-label={`Các lần sửa ${r.violation_name}`}
                                onClick={() => setHistory(r.id)}
                              >
                                Các lần sửa
                              </Button>
                            </div>
                          )}
                        </li>
                      ))}
                    </ul>
                  </section>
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
            {query.data && (onRules ? !rules.length : !query.data.records.length) && (
              <p className="rounded-xl border p-8 text-center text-muted-foreground">
                {!onRules && (search.from || search.to)
                  ? "Không có biên bản nào trong thời gian này."
                  : "Không có gì để hiện."}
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
            {form && (
              <Button variant="ghost" onClick={() => setForm(null)}>
                Đóng
              </Button>
            )}
            {form === "rule" && editing && (
              <Button
                variant="link"
                className="sm:hidden"
                onClick={() => {
                  setForm(null);
                  setHistory(editing.id);
                }}
              >
                Xem các lần sửa lỗi này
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
                onSaved={(id) => {
                  setForm(null);
                  setDetail(id ?? "");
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
    </>
  );
}
