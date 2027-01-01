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
import { deleteTemplate, listChecklists } from "@/lib/operations.functions";
import { kinds, type Template } from "@/lib/operations";
import { TemplateSummary } from "@/components/TemplateSummary";
import { TaskBoard } from "@/components/TaskBoard";
import { QuickAddTask } from "@/components/QuickAddTask";
import { CopyTemplate } from "@/components/CopyTemplate";
import { TemplateForm } from "@/components/ChecklistForms";
import { OperationError, Pagination, useOperationalWrite } from "@/components/OperationalUI";
import { ConfirmButton } from "@/components/ConfirmButton";
import { DayNav } from "@/components/StockDayNav";
import { Tabs, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { ChecklistDay, useChecklistDay } from "@/components/ChecklistDay";
import { ChecklistBacklog } from "@/components/ChecklistBacklog";
import { MorningReminder } from "@/components/StockMorning";
import { ChecklistReport } from "@/components/ChecklistReport";
import { InitiativePoints } from "@/components/InitiativePoints";
import { localDate } from "@/lib/performance";
export const Route = createFileRoute("/_authenticated/checklist-ca")({
  validateSearch: z.object({
    q: z.string().optional(),
    date: z.string().optional(),
    kind: z.string().optional(),
    tab: z.string().optional(),
    page: z.number().optional(),
    view: z.string().optional(),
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
    ...(search.q ? { q: search.q } : {}),
    ...(search.kind === "shift" ||
    search.kind === "opening" ||
    search.kind === "handover" ||
    search.kind === "closing"
      ? { kind: search.kind }
      : {}),
    page,
  };
  const manager =
    store === "all"
      ? !!access?.stores.some((s) => can(access, "employees.read", s.id))
      : can(access, "employees.read", store);
  const rows = useQuery({
    queryKey: ["v1-checklists", access?.userId, data],
    queryFn: () => fetch({ data }),
    enabled: manager && search.tab === "templates",
    retry: false,
  });
  const [adding, setAdding] = useState(false);
  const [edit, setEdit] = useState<Template | null | undefined>();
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
    // The templates are for Quản lý and above; the work of a shift is all in "Hôm nay" (Owner 2026-12-25).
    ...(manager ? [["templates", "Mẫu checklist"]] : []),
  ] as [string, string][];
  const tab = tabs.some(([k]) => k === search.tab) ? search.tab! : "today";
  const templates = tab === "templates";
  // Every task of the store on one board; the lists as they are behind "Theo từng ca".
  const board = templates && manage && search.view !== "ca";
  return (
    <>
      <PageHeader
        title="Checklist ca"
        desc="Việc cần làm của ca sáng, ca chiều, ca tối"
        action={
          manage &&
          templates && (
            <div className="flex flex-wrap gap-2">
              {!board && <Button onClick={() => setAdding(true)}>Thêm việc</Button>}
              <Button variant="outline" onClick={() => setEdit(null)}>
                Thêm mẫu checklist
              </Button>
            </div>
          )
        }
      />
      <PickStoreNotice what="xem và làm checklist" />
      {!manager && <MorningReminder store={store} />}
      {tabs.length > 1 && (
        <Tabs
          activationMode="manual"
          value={tab}
          onValueChange={(k) => void navigate({ search: { tab: k } })}
        >
          <TabsList className="mb-4" aria-label="Các mục của checklist">
            {tabs.map(([k, v]) => (
              <TabsTrigger key={k} value={k}>
                {v}
                {k === "ton-dong" && !!waiting && (
                  <span className="ml-1 rounded-full bg-violet-600 px-2 text-xs text-white">
                    {waiting}
                  </span>
                )}
              </TabsTrigger>
            ))}
          </TabsList>
        </Tabs>
      )}
      {tab === "today" && store !== "all" && (
        <>
          {reports && (
            <div className="mb-4">
              <DayNav
                date={date}
                today={localDate()}
                onDate={(d) => void navigate({ search: { tab: "today", date: d } })}
              />
            </div>
          )}
          <ChecklistDay store={store} {...(date !== localDate() ? { date } : {})} />
        </>
      )}
      {tab === "ton-dong" && <ChecklistBacklog store={store} />}
      {tab === "chu-dong" && <InitiativePoints store={store} />}
      {tab === "bao-cao" && <ChecklistReport store={store} />}
      {templates && manage && (
        <div className="mb-4 grid grid-cols-2 gap-2 sm:max-w-sm" role="group" aria-label="Cách xem">
          {(
            [
              [true, "Tất cả việc"],
              [false, "Theo từng ca"],
            ] as const
          ).map(([on, text]) => (
            <Button
              key={text}
              variant={board === on ? "secondary" : "outline"}
              className="h-11"
              aria-pressed={board === on}
              onClick={() =>
                void navigate({ search: { tab: "templates", ...(on ? {} : { view: "ca" }) } })
              }
            >
              {text}
            </Button>
          ))}
        </div>
      )}
      {board && <TaskBoard key={store} storeId={store} />}
      {templates && !board && (
        <>
          <div className="mb-4 grid gap-3 sm:grid-cols-2">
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
          ) : (
            <>
              <div className="grid gap-4 md:grid-cols-2">
                {rows.data?.templates.map((t) => (
                  <article key={t.id} className="space-y-3 rounded-xl border bg-card p-5">
                    <TemplateSummary
                      t={t}
                      storeName={access?.stores.find((s) => s.id === t.store_id)?.store_name}
                    />
                    <div className="flex flex-wrap gap-2">
                      {can(access, "content.manage", t.store_id) && (
                        <Button variant="outline" onClick={() => setEdit(t)}>
                          Sửa mẫu
                        </Button>
                      )}
                      <CopyTemplate
                        t={t}
                        stores={(access?.stores ?? []).filter(
                          (s) =>
                            s.id !== t.store_id &&
                            s.is_active &&
                            can(access, "content.manage", s.id),
                        )}
                        onOpenCopy={setEdit}
                      />
                      {can(access, "content.manage", t.store_id) && !t.is_active && (
                        <DeleteTemplate t={t} />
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
          )}
        </>
      )}
      {adding && manage && (
        <QuickAddTask
          storeId={store}
          storeName={access?.stores.find((s) => s.id === store)?.store_name}
          onClose={() => setAdding(false)}
        />
      )}
      {edit !== undefined && (
        <TemplateForm
          template={edit}
          storeId={edit?.store_id ?? store}
          storeName={access?.stores.find((s) => s.id === (edit?.store_id ?? store))?.store_name}
          onClose={() => setEdit(undefined)}
        />
      )}
    </>
  );
}
/** SQL 102. Only for a template that is switched off, so a list staff use cannot disappear by a slip. */
export function DeleteTemplate({ t }: { t: Template }) {
  const run = useServerFn(deleteTemplate);
  const del = useOperationalWrite((data: { id: string; store_id: string }) => run({ data }));
  return (
    <>
      <ConfirmButton
        label="Xóa mẫu"
        title={`Xóa mẫu “${t.name}”?`}
        variant="ghost"
        disabled={del.isPending}
        onConfirm={() => del.mutate({ id: t.id, store_id: t.store_id })}
      >
        <p>
          Mẫu sẽ không còn trong danh sách. Checklist và điểm của các ngày đã qua vẫn giữ nguyên.
        </p>
      </ConfirmButton>
      <OperationError error={del.error} />
    </>
  );
}
