import { createFileRoute } from "@tanstack/react-router";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useState } from "react";
import { z } from "zod";
import { PageHeader } from "@/components/AppShell";
import { useAuth } from "@/components/AuthProvider";
import { PickStoreNotice, useStore } from "@/components/StoreContext";
import { can } from "@/lib/access";
import { decideMaterial, listTraining, saveMaterial } from "@/lib/operations.functions";
import { PersonName } from "@/components/PersonName";
import {
  statuses,
  canApproveMaterial,
  currentCompletion,
  type Material,
  type Category,
} from "@/lib/operations";
import { MaterialForm, CategoryForm, MaterialDetails } from "@/components/TrainingForms";
import {
  OperationError,
  Pagination,
  PrivateFile,
  useOperationalWrite,
} from "@/components/OperationalUI";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
export const Route = createFileRoute("/_authenticated/dao-tao")({
  validateSearch: z.object({
    q: z.string().optional(),
    status: z.string().optional(),
    category: z.string().optional(),
    page: z.number().optional(),
    tab: z.string().optional(),
  }),
  head: () => ({
    meta: [
      { title: "Đào tạo — Brewsip Staff" },
      { name: "description", content: "Thư viện và lịch sử đào tạo nhân viên Brewsip" },
      { property: "og:title", content: "Đào tạo — Brewsip Staff" },
      { property: "og:description", content: "Thư viện và lịch sử đào tạo nhân viên Brewsip" },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: Training,
});
function Training() {
  const { access } = useAuth();
  const { store } = useStore();
  const search = Route.useSearch();
  const navigate = Route.useNavigate();
  const fetch = useServerFn(listTraining);
  const page = Math.max(1, Math.min(10000, Math.floor(search.page ?? 1)));
  const data: Parameters<typeof fetch>[0]["data"] = {
    ...(store && store !== "all" ? { store } : {}),
    ...(search.q ? { q: search.q } : {}),
    ...(search.status === "draft" ||
    search.status === "review" ||
    search.status === "published" ||
    search.status === "archived" ||
    search.status === "rejected" ||
    search.status === "changes_requested"
      ? { status: search.status }
      : {}),
    ...(z.uuid().safeParse(search.category).success ? { category: search.category! } : {}),
    page,
  };
  const rows = useQuery({
    queryKey: ["v1-training", access?.userId, data],
    queryFn: () => fetch({ data }),
    enabled: !!access,
    retry: false,
  });
  const manage = store !== "all" && can(access, "content.manage", store);
  const [edit, setEdit] = useState<Material | null | undefined>();
  const save = useServerFn(saveMaterial);
  const approve = useOperationalWrite((m: Material) =>
    save({ data: { ...m, status: "published", expected_revision: m.revision } }),
  );
  const [category, setCategory] = useState<Category | null | undefined>();
  const [detail, setDetail] = useState<Material | null>(null);
  const active = detail ? (rows.data?.materials.find((m) => m.id === detail.id) ?? detail) : null;
  const materials = rows.data?.materials ?? [];
  const done = materials.filter(
    (m) => m.status === "published" && currentCompletion(m, rows.data?.completions ?? []),
  ).length;
  const published = materials.filter((m) => m.status === "published").length;
  return (
    <>
      <PageHeader
        title="Đào tạo"
        desc="Tài liệu được phân công theo cửa hàng và vai trò; lịch sử học được giữ theo phiên bản."
        action={
          manage && (
            <div className="flex flex-wrap gap-2">
              <Button variant="outline" onClick={() => setCategory(null)}>
                Thêm danh mục
              </Button>
              <Button onClick={() => setEdit(null)}>Thêm tài liệu</Button>
            </div>
          )
        }
      />
      <PickStoreNotice what="thêm tài liệu và danh mục đào tạo" />
      <div className="mb-4 flex flex-wrap gap-2">
        <Button
          variant={search.tab !== "history" ? "default" : "outline"}
          onClick={() => {
            void navigate({ search: (prev) => ({ ...prev, tab: "library" }) });
          }}
        >
          Thư viện đào tạo
        </Button>
        <Button
          variant={search.tab === "history" ? "default" : "outline"}
          onClick={() => {
            void navigate({ search: (prev) => ({ ...prev, tab: "history" }) });
          }}
        >
          Lịch sử đào tạo
        </Button>
      </div>
      {search.tab !== "history" && (
        <>
          <div className="mb-4 grid gap-3 sm:grid-cols-3">
            <Input
              aria-label="Tìm tài liệu"
              placeholder="Tìm tài liệu…"
              value={search.q ?? ""}
              onChange={(e) => {
                void navigate({
                  search: (prev) => ({ ...prev, q: e.target.value, page: 1 }),
                  replace: true,
                });
              }}
            />
            <select
              aria-label="Lọc trạng thái tài liệu"
              className="h-10 rounded-md border bg-background px-3"
              value={search.status ?? ""}
              onChange={(e) => {
                void navigate({ search: (prev) => ({ ...prev, status: e.target.value, page: 1 }) });
              }}
            >
              <option value="">Tất cả trạng thái</option>
              {Object.entries(statuses).map(([k, v]) => (
                <option key={k} value={k}>
                  {v}
                </option>
              ))}
            </select>
            <select
              aria-label="Lọc danh mục"
              className="h-10 rounded-md border bg-background px-3"
              value={search.category ?? ""}
              onChange={(e) => {
                void navigate({
                  search: (prev) => ({ ...prev, category: e.target.value, page: 1 }),
                });
              }}
            >
              <option value="">Tất cả danh mục</option>
              {rows.data?.categories.map((c) => (
                <option key={c.id} value={c.id}>
                  {c.name}
                  {c.is_archived ? " (lưu trữ)" : ""}
                </option>
              ))}
            </select>
          </div>
          {rows.data && (
            <p className="mb-4 rounded-lg bg-muted p-3 text-sm">
              Đã học {done}/{published} tài liệu đang áp dụng trên trang này.
            </p>
          )}
        </>
      )}
      <OperationError error={approve.error} />
      {rows.isPending ? (
        <p role="status">Đang tải thư viện đào tạo…</p>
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
      ) : search.tab === "history" ? (
        <div className="space-y-3">
          {rows.data?.history.length ? (
            rows.data.history.map((h) => (
              <article key={h.id} className="rounded-xl border bg-card p-4">
                <h2 className="font-medium">{h.material_snapshot.title}</h2>
                <p className="text-sm text-muted-foreground">
                  Phiên bản {h.material_revision} · Hoàn thành{" "}
                  {new Date(h.completed_at).toLocaleString("vi-VN")}
                </p>
                <p className="mt-2 whitespace-pre-wrap text-sm">{h.material_snapshot.body}</p>
                {h.material_snapshot.attachment_paths.map((path) => (
                  <PrivateFile key={path} path={path} />
                ))}
              </article>
            ))
          ) : (
            <p className="rounded-xl border p-8 text-center text-muted-foreground">
              Chưa có lịch sử hoàn thành đào tạo.
            </p>
          )}
          <p className="text-xs text-muted-foreground">
            Hiển thị tối đa 100 lần hoàn thành gần nhất; lịch sử cũ vẫn được lưu.
          </p>
        </div>
      ) : (
        <>
          <div className="grid gap-4 md:grid-cols-2 xl:grid-cols-3">
            {materials.map((m) => (
              <article key={m.id} className="flex flex-col gap-3 rounded-xl border bg-card p-5">
                <div className="flex justify-between gap-2 text-xs">
                  <span className="rounded-full bg-muted px-2 py-1">{statuses[m.status]}</span>
                  <span className="text-muted-foreground">Phiên bản {m.revision}</span>
                </div>
                <h2 className="font-semibold">{m.title}</h2>
                <p className="text-sm text-muted-foreground">{m.description || "Chưa có mô tả"}</p>
                <p className="text-xs text-muted-foreground">
                  {access?.stores.find((s) => s.id === m.store_id)?.store_name} ·{" "}
                  {rows.data?.categories.find((c) => c.id === m.category_id)?.name ??
                    "Chưa phân loại"}
                </p>
                <p className="text-xs">
                  {currentCompletion(m, rows.data?.completions ?? [])
                    ? "Đã hoàn thành phiên bản hiện tại"
                    : "Chưa hoàn thành phiên bản hiện tại"}
                </p>
                <div className="mt-auto flex gap-2">
                  <Button variant="outline" onClick={() => setDetail(m)}>
                    Đọc tài liệu
                  </Button>
                  {can(access, "content.manage", m.store_id) && (
                    <Button variant="ghost" onClick={() => setEdit(m)}>
                      Chỉnh sửa
                    </Button>
                  )}
                  {m.status === "review" && canApproveMaterial(access, m, m.store_id) && (
                    <Button disabled={approve.isPending} onClick={() => approve.mutate(m)}>
                      Duyệt và áp dụng
                    </Button>
                  )}
                </div>
                {m.status === "review" && canApproveMaterial(access, m, m.store_id) && (
                  <ReturnMaterial id={m.id} />
                )}
                {m.status === "review" && (
                  <p className="text-xs text-muted-foreground">
                    Đang chờ Owner hoặc người được ủy quyền duyệt. Người soạn không tự duyệt được.
                  </p>
                )}
                {(m.status === "rejected" || m.status === "changes_requested") && (
                  <p className="rounded-md bg-amber-50 p-2 text-xs text-amber-900">
                    {statuses[m.status]}
                    {m.reviewed_by ? (
                      <>
                        {" "}
                        bởi <PersonName id={m.reviewed_by} />
                      </>
                    ) : null}
                    {m.review_note ? ` · Lý do: ${m.review_note}` : ""}. Người soạn bấm “Chỉnh sửa”,
                    sửa rồi chọn “Gửi duyệt”.
                  </p>
                )}
              </article>
            ))}
          </div>
          {!materials.length && (
            <p className="rounded-xl border p-8 text-center text-muted-foreground">
              Chưa có tài liệu phù hợp.
            </p>
          )}
          <Pagination
            page={page}
            count={rows.data?.count ?? 0}
            onPage={(p) => {
              void navigate({ search: (prev) => ({ ...prev, page: p }) });
            }}
          />
          {manage && (
            <section className="mt-6 space-y-2">
              <h2 className="font-semibold">Quản lý danh mục</h2>
              {rows.data?.categories
                .filter((c) => c.store_id === store)
                .map((c) => (
                  <div
                    key={c.id}
                    className="flex items-center justify-between rounded-lg border p-3"
                  >
                    <span>
                      {c.name}
                      {c.is_archived ? " · Đã lưu trữ" : ""}
                    </span>
                    <Button variant="ghost" onClick={() => setCategory(c)}>
                      Sửa danh mục
                    </Button>
                  </div>
                ))}
            </section>
          )}
        </>
      )}
      {edit !== undefined && (
        <MaterialForm
          material={edit}
          storeId={edit?.store_id ?? store}
          categories={rows.data?.categories ?? []}
          onClose={() => setEdit(undefined)}
        />
      )}
      {category !== undefined && (
        <CategoryForm
          category={category}
          storeId={category?.store_id ?? store}
          onClose={() => setCategory(undefined)}
        />
      )}
      {active && (
        <MaterialDetails
          material={active}
          completions={rows.data?.completions ?? []}
          onClose={() => setDetail(null)}
        />
      )}
    </>
  );
}

/** N2: return a material to its author with a reason ("Yêu cầu chỉnh sửa") or reject it. */
function ReturnMaterial({ id }: { id: string }) {
  const [note, setNote] = useState("");
  const decide = useServerFn(decideMaterial);
  const w = useOperationalWrite((d: { action: "reject" | "request_changes" }) =>
    decide({ data: { id, action: d.action, note } }),
  );
  return (
    <div className="space-y-2 rounded-lg bg-muted p-2">
      <label className="block text-xs">
        Lý do trả lại (bắt buộc)
        <input
          className="mt-1 w-full rounded-md border bg-background px-2 py-1 text-sm"
          aria-label="Lý do trả lại tài liệu"
          value={note}
          onChange={(e) => setNote(e.target.value)}
        />
      </label>
      <div className="flex flex-wrap gap-2">
        <Button
          size="sm"
          variant="outline"
          disabled={w.isPending || !note.trim()}
          onClick={() => w.mutate({ action: "request_changes" })}
        >
          Yêu cầu chỉnh sửa
        </Button>
        <Button
          size="sm"
          variant="outline"
          disabled={w.isPending || !note.trim()}
          onClick={() => w.mutate({ action: "reject" })}
        >
          Từ chối
        </Button>
      </div>
      {w.error && (
        <p role="alert" className="text-xs text-destructive">
          {w.error}
        </p>
      )}
    </div>
  );
}
