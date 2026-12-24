import { createFileRoute } from "@tanstack/react-router";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useState } from "react";
import { z } from "zod";
import { useAuth } from "@/components/AuthProvider";
import { PickStoreNotice, useStore } from "@/components/StoreContext";
import { PageHeader } from "@/components/AppShell";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { can } from "@/lib/access";
import { listChecklists } from "@/lib/operations.functions";
import { kinds, weekdayText, type Template } from "@/lib/operations";
import { TemplateForm, ShiftDetails } from "@/components/ChecklistForms";
import { OperationError, Pagination } from "@/components/OperationalUI";
import { ChecklistDay, useChecklistDay } from "@/components/ChecklistDay";
import { ChecklistBacklog } from "@/components/ChecklistBacklog";
import { ChecklistReport } from "@/components/ChecklistReport";
import { InitiativePoints } from "@/components/InitiativePoints";
import { PRIORITY, SLOTS, slotOf } from "@/lib/checklist";
import { localDate } from "@/lib/performance";
export const Route = createFileRoute("/_authenticated/checklist-ca")({
  validateSearch: z.object({
    q: z.string().optional(),
    date: z.string().optional(),
    kind: z.string().optional(),
    tab: z.string().optional(),
    page: z.number().optional(),
  }),
  head: () => ({
    meta: [
      { title: "Checklist ca — Brewsip Staff" },
      { name: "description", content: "Checklist chung theo cửa hàng, ngày và ca tại Brewsip" },
      { property: "og:title", content: "Checklist ca — Brewsip Staff" },
      {
        property: "og:description",
        content: "Checklist chung theo cửa hàng, ngày và ca tại Brewsip",
      },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: Checklists,
});
function Checklists() {
  const { access } = useAuth();
  const { store } = useStore();
  const search = Route.useSearch();
  const navigate = Route.useNavigate();
  const date = z.iso.date().safeParse(search.date).success ? search.date! : localDate();
  const page = Math.max(1, Math.min(10000, Math.floor(search.page ?? 1)));
  const fetch = useServerFn(listChecklists);
  const data: Parameters<typeof fetch>[0]["data"] = {
    ...(store && store !== "all" ? { store } : {}),
    date,
    ...(search.q ? { q: search.q } : {}),
    ...(search.kind === "shift" ||
    search.kind === "opening" ||
    search.kind === "handover" ||
    search.kind === "closing"
      ? { kind: search.kind }
      : {}),
    page,
  };
  const rows = useQuery({
    queryKey: ["v1-checklists", access?.userId, data],
    queryFn: () => fetch({ data }),
    enabled: !!access && (search.tab === "runs" || search.tab === "templates"),
    retry: false,
  });
  const [edit, setEdit] = useState<Template | null | undefined>();
  const [detail, setDetail] = useState<string | null>(null);
  const manage = store !== "all" && can(access, "content.manage", store);
  const day = useChecklistDay(store);
  const waiting = day.data?.tasks.filter((t) => t.review_status === "pending").length;
  const reports =
    store === "all"
      ? !!access?.stores.some((s) => can(access, "employees.read", s.id))
      : !!day.data?.can_report;
  const tabs = [
    ["today", "Hôm nay"],
    // Nhân viên and Trưởng ca are not told about "Điểm chủ động" (Owner 2026-12-24).
    ...(reports && store !== "all"
      ? [
          ["ton-dong", "Việc tồn đọng"],
          ["chu-dong", "Điểm chủ động"],
        ]
      : []),
    ...(reports ? [["bao-cao", "Báo cáo"]] : []),
    ["runs", "Chấm điểm ca"],
    ["templates", "Mẫu checklist"],
  ] as [string, string][];
  const tab = tabs.some(([k]) => k === search.tab) ? search.tab! : "today";
  const templates = tab === "templates";
  return (
    <>
      <PageHeader
        title="Checklist ca"
        desc="Việc cần làm của ca sáng, ca chiều, ca tối"
        action={
          manage && templates && <Button onClick={() => setEdit(null)}>Thêm mẫu checklist</Button>
        }
      />
      <PickStoreNotice what="xem và làm checklist" />
      <nav className="mb-4 flex gap-2 overflow-x-auto pb-1" aria-label="Các mục của checklist">
        {tabs.map(([k, v]) => (
          <Button
            key={k}
            className="min-h-11 shrink-0"
            variant={tab === k ? "default" : "outline"}
            aria-current={tab === k ? "page" : undefined}
            onClick={() => void navigate({ search: { tab: k } })}
          >
            {v}
            {k === "ton-dong" && !!waiting && (
              <span className="ml-1 rounded-full bg-violet-600 px-2 text-xs text-white">
                {waiting}
              </span>
            )}
          </Button>
        ))}
      </nav>
      {tab === "today" && store !== "all" && (
        <>
          {reports && (
            <Input
              type="date"
              aria-label="Xem ngày"
              className="mb-4 h-11 max-w-44"
              value={date}
              max={localDate()}
              onChange={(e) =>
                e.target.value && void navigate({ search: { tab: "today", date: e.target.value } })
              }
            />
          )}
          <ChecklistDay store={store} {...(date !== localDate() ? { date } : {})} />
        </>
      )}
      {tab === "ton-dong" && <ChecklistBacklog store={store} />}
      {tab === "chu-dong" && <InitiativePoints store={store} />}
      {tab === "bao-cao" && <ChecklistReport store={store} />}
      {(templates || tab === "runs") && (
        <>
          <div className="mb-4 grid gap-3 sm:grid-cols-3">
            <Input
              type="date"
              aria-label="Ngày checklist"
              value={date}
              onChange={(e) => {
                void navigate({ search: (p) => ({ ...p, date: e.target.value, page: 1 }) });
              }}
            />
            <select
              aria-label="Lọc loại checklist"
              className="h-10 rounded-md border bg-background px-3"
              value={search.kind ?? ""}
              onChange={(e) => {
                void navigate({ search: (p) => ({ ...p, kind: e.target.value, page: 1 }) });
              }}
            >
              <option value="">Tất cả loại checklist</option>
              {Object.entries(kinds).map(([k, v]) => (
                <option key={k} value={k}>
                  {v}
                </option>
              ))}
            </select>
            {templates && (
              <Input
                aria-label="Tìm mẫu checklist"
                placeholder="Tìm mẫu checklist…"
                value={search.q ?? ""}
                onChange={(e) => {
                  void navigate({
                    search: (p) => ({ ...p, q: e.target.value, page: 1 }),
                    replace: true,
                  });
                }}
              />
            )}
          </div>
          {rows.isPending ? (
            <p role="status">Đang tải checklist…</p>
          ) : rows.error ? (
            <div>
              <OperationError error={rows.error.message} />
              <Button
                variant="outline"
                onClick={() => {
                  void rows.refetch();
                }}
              >
                Thử lại
              </Button>
            </div>
          ) : templates ? (
            <>
              <div className="grid gap-4 md:grid-cols-2">
                {rows.data?.templates.map((t) => (
                  <article key={t.id} className="space-y-3 rounded-xl border bg-card p-5">
                    <h2 className="font-semibold">{t.name}</h2>
                    <p className="text-sm text-muted-foreground">
                      {SLOTS[slotOf(t)]} · {t.is_active ? "Đang dùng" : "Ngừng dùng"}
                    </p>
                    <p className="text-xs">
                      {access?.stores.find((s) => s.id === t.store_id)?.store_name} ·{" "}
                      {t.items.length} việc
                    </p>
                    <ol className="list-inside list-decimal space-y-1 text-sm">
                      {t.items.map((i) => (
                        <li key={i.id}>
                          {i.time ? `${i.time} · ` : ""}
                          {i.label}
                          {weekdayText(i.weekdays) ? ` (${weekdayText(i.weekdays)})` : ""}
                          {i.required ? " (bắt buộc)" : ""}
                          {i.evidence_required ? " · cần chụp ảnh" : ""}
                          {i.priority && i.priority !== "normal"
                            ? ` · ${PRIORITY[i.priority].toLowerCase()}`
                            : ""}
                          {i.transferable === false ? " · phải xong trong ca" : ""}
                        </li>
                      ))}
                    </ol>
                    <div className="flex flex-wrap gap-2">
                      {can(access, "content.manage", t.store_id) && (
                        <Button variant="outline" onClick={() => setEdit(t)}>
                          Sửa mẫu
                        </Button>
                      )}
                    </div>
                  </article>
                ))}
              </div>
              {!rows.data?.templates.length && (
                <p className="rounded-xl border p-8 text-center text-muted-foreground">
                  Chưa có mẫu checklist nào.
                </p>
              )}
              <Pagination
                page={page}
                count={rows.data?.templateCount ?? 0}
                onPage={(p) => {
                  void navigate({ search: (prev) => ({ ...prev, page: p }) });
                }}
              />
            </>
          ) : (
            <>
              <div className="space-y-3">
                {rows.data?.runs.map((r) => (
                  <article
                    key={r.id}
                    className="grid gap-3 rounded-xl border bg-card p-4 sm:grid-cols-[1fr_auto]"
                  >
                    <div>
                      <h2 className="font-semibold">
                        {r.template_snapshot.name}
                        {r.shift && r.shift !== r.template_snapshot.name ? ` · ${r.shift}` : ""}
                      </h2>
                      <p className="text-sm text-muted-foreground">
                        {access?.stores.find((s) => s.id === r.store_id)?.store_name} ·{" "}
                        {kinds[r.kind]}
                      </p>
                      <p className="mt-1 text-sm">
                        {r.status === "completed" ? "Đã xong" : "Đang làm"}
                      </p>
                    </div>
                    <Button variant="outline" onClick={() => setDetail(r.id)}>
                      Xem và chấm điểm
                    </Button>
                  </article>
                ))}
              </div>
              {!rows.data?.runs.length && (
                <p className="rounded-xl border p-8 text-center text-muted-foreground">
                  Ngày này chưa có checklist nào.
                </p>
              )}
              <Pagination
                page={page}
                count={rows.data?.runCount ?? 0}
                onPage={(p) => {
                  void navigate({ search: (prev) => ({ ...prev, page: p }) });
                }}
              />
            </>
          )}
        </>
      )}
      {edit !== undefined && (
        <TemplateForm
          template={edit}
          storeId={edit?.store_id ?? store}
          onClose={() => setEdit(undefined)}
        />
      )}
      {detail && <ShiftDetails id={detail} onClose={() => setDetail(null)} />}
    </>
  );
}
