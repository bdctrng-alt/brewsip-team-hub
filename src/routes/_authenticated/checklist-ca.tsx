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
import { listChecklists, startDay } from "@/lib/operations.functions";
import { getOnShift } from "@/lib/attendance.functions";
import { kinds, weekdayText, type Template } from "@/lib/operations";
import { TemplateForm, StartShiftForm, ShiftDetails } from "@/components/ChecklistForms";
import { OperationError, Pagination, useOperationalWrite } from "@/components/OperationalUI";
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
  const date = z.iso.date().safeParse(search.date).success
    ? search.date!
    : new Intl.DateTimeFormat("sv-SE", { timeZone: "Asia/Ho_Chi_Minh" }).format(new Date());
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
    enabled: !!access,
    retry: false,
  });
  const [edit, setEdit] = useState<Template | null | undefined>();
  const [start, setStart] = useState<Template | null>(null);
  const [detail, setDetail] = useState<string | null>(null);
  const manage = store !== "all" && can(access, "content.manage", store);
  const templates = search.tab === "templates";
  const openDay = useServerFn(startDay);
  const day = useOperationalWrite((d: { store_id: string; run_date: string }) =>
    openDay({ data: d }),
  );
  const canOpenDay = store !== "all" && can(access, "checklist.perform", store);
  const onShiftFn = useServerFn(getOnShift);
  const shift = useQuery({
    queryKey: ["v1-on-shift", access?.userId, store],
    queryFn: () => onShiftFn({ data: { store } }),
    enabled: !!access && store !== "all",
    retry: false,
  });
  return (
    <>
      <PageHeader
        title="Checklist ca"
        desc="Mỗi ca dùng chung một checklist. Vi phạm và điểm của từng người được ghi nhận riêng."
        action={manage && <Button onClick={() => setEdit(null)}>Thêm mẫu checklist</Button>}
      />
      <PickStoreNotice what="tạo mẫu checklist và mở ca" />
      {shift.data?.required && !shift.data.on_shift && (
        <p
          role="alert"
          className="mb-4 rounded-lg border border-amber-300 bg-amber-50 p-3 text-sm text-amber-950"
        >
          Bạn chưa Vào ca nên chưa tick checklist được. Hãy quét mã QR ở quầy và bấm{" "}
          <strong>Vào ca</strong> trước.
        </p>
      )}
      <div className="mb-4 flex gap-2">
        <Button
          variant={!templates ? "default" : "outline"}
          onClick={() => {
            void navigate({ search: (p) => ({ ...p, tab: "runs", page: 1 }) });
          }}
        >
          Phiên checklist
        </Button>
        <Button
          variant={templates ? "default" : "outline"}
          onClick={() => {
            void navigate({ search: (p) => ({ ...p, tab: "templates", page: 1 }) });
          }}
        >
          Mẫu checklist
        </Button>
      </div>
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
                  {kinds[t.kind]} · Phiên bản {t.version} ·{" "}
                  {t.is_active ? "Đang áp dụng" : "Ngừng sử dụng"}
                </p>
                <p className="text-xs">
                  {access?.stores.find((s) => s.id === t.store_id)?.store_name} · {t.items.length}{" "}
                  hạng mục
                </p>
                <ol className="list-inside list-decimal space-y-1 text-sm">
                  {t.items.map((i) => (
                    <li key={i.id}>
                      {i.time ? `${i.time} · ` : ""}
                      {i.label}
                      {weekdayText(i.weekdays) ? ` (${weekdayText(i.weekdays)})` : ""}
                      {i.required ? " *" : ""}
                      {i.evidence_required ? " · Có ảnh" : ""}
                    </li>
                  ))}
                </ol>
                <div className="flex flex-wrap gap-2">
                  {t.is_active && can(access, "checklist.perform", t.store_id) && (
                    <Button onClick={() => setStart(t)}>Tạo / tham gia ca</Button>
                  )}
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
              Chưa có mẫu checklist phù hợp.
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
          {canOpenDay && (
            <div className="mb-4 space-y-2 rounded-xl border bg-card p-4">
              <p className="text-sm text-muted-foreground">
                Mở cùng lúc checklist của tất cả các ca trong ngày (mẫu loại “Ca làm việc”). Ca
                trước rảnh có thể làm trước việc của ca sau; app ghi lại ai làm và lúc mấy giờ.
              </p>
              <Button
                disabled={day.isPending}
                onClick={() => day.mutate({ store_id: store, run_date: date })}
              >
                {day.isPending ? "Đang mở…" : "Mở checklist cả ngày"}
              </Button>
              <OperationError error={day.error} />
            </div>
          )}
          <div className="space-y-3">
            {rows.data?.runs.map((r) => (
              <article
                key={r.id}
                className="grid gap-3 rounded-xl border bg-card p-4 sm:grid-cols-[1fr_auto]"
              >
                <div>
                  <h2 className="font-semibold">
                    {r.template_snapshot.name} · {r.shift}
                  </h2>
                  <p className="text-sm text-muted-foreground">
                    {access?.stores.find((s) => s.id === r.store_id)?.store_name} · {kinds[r.kind]}{" "}
                    · Phiên bản {r.template_snapshot.version}
                  </p>
                  <p className="mt-1 text-sm">
                    {r.status === "completed" ? "Đã hoàn thành" : "Đang thực hiện"}
                  </p>
                </div>
                <Button variant="outline" onClick={() => setDetail(r.id)}>
                  Chi tiết phiên ca
                </Button>
              </article>
            ))}
          </div>
          {!rows.data?.runs.length && (
            <p className="rounded-xl border p-8 text-center text-muted-foreground">
              Chưa có phiên checklist trong ngày này. Chọn Mẫu checklist để tạo hoặc tham gia ca.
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
      {edit !== undefined && (
        <TemplateForm
          template={edit}
          storeId={edit?.store_id ?? store}
          onClose={() => setEdit(undefined)}
        />
      )}
      {start && (
        <StartShiftForm
          template={start}
          date={date}
          onClose={() => setStart(null)}
          onStarted={(id) => {
            setStart(null);
            setDetail(id);
          }}
        />
      )}
      {detail && <ShiftDetails id={detail} onClose={() => setDetail(null)} />}
    </>
  );
}
