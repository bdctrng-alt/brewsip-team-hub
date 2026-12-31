import { createFileRoute } from "@tanstack/react-router";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useState } from "react";
import { z } from "zod";
import { PageHeader } from "@/components/AppShell";
import { Tabs, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { useAuth } from "@/components/AuthProvider";
import { PickStoreNotice, useStore } from "@/components/StoreContext";
import { can, isFrontline } from "@/lib/access";
import {
  copyMaterial,
  decideMaterial,
  getReaders,
  listTraining,
  saveCategory,
  saveMaterial,
} from "@/lib/operations.functions";
import { ConfirmButton } from "@/components/ConfirmButton";
import { LoadError } from "@/components/LoadError";
import { PersonName } from "@/components/PersonName";
import {
  statuses,
  canApproveMaterial,
  currentCompletion,
  type Material,
  type Category,
} from "@/lib/operations";
import { ReadersButton } from "@/components/TrainingQuiz";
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
  const readersFn = useServerFn(getReaders);
  const readers = useQuery({
    queryKey: ["v1-training", "readers", access?.userId, store],
    queryFn: () => readersFn({ data: store && store !== "all" ? { store } : {} }),
    enabled: !!access && !isFrontline(access),
    retry: false,
  });
  const manage = store !== "all" && can(access, "content.manage", store);
  // Nhân viên only ever get what is in use, a status filter would do nothing for them.
  const sees = !!access?.owner || !!access?.stores.some((s) => can(access, "content.manage", s.id));
  const [edit, setEdit] = useState<Material | null | undefined>();
  const [copied, setCopied] = useState<string[] | undefined>();
  const copyFn = useServerFn(copyMaterial);
  const copy = useOperationalWrite(
    (d: { id: string; store_id: string }) => copyFn({ data: d }),
    (r) => {
      setCopied(r.missing);
      setEdit(r.material);
    },
    true,
  );
  /** A copy belongs to the store being viewed, else to the first one of this person that uses the original. */
  const copyTo = (m: Material) =>
    (store && store !== "all"
      ? [store]
      : [m.store_id, ...(m.use?.stores.map((s) => s.id) ?? [])]
    ).find((s) => can(access, "content.manage", s));
  const save = useServerFn(saveMaterial);
  const approve = useOperationalWrite((m: Material) =>
    save({ data: { ...m, status: "published", expected_revision: m.revision } }),
  );
  const [category, setCategory] = useState<Category | null | undefined>();
  const [detail, setDetail] = useState<Material | null>(null);
  const active = detail ? (rows.data?.materials.find((m) => m.id === detail.id) ?? detail) : null;
  const materials = rows.data?.materials ?? [];
  const ownCategories = rows.data?.categories.filter((c) => c.store_id === store) ?? [];
  const first = materials.find(
    (m) => m.status === "review" && canApproveMaterial(access, m, m.store_id),
  );
  const done = materials.filter(
    (m) => m.use?.learn && currentCompletion(m, rows.data?.completions ?? []),
  ).length;
  const learned = (m: Material) => currentCompletion(m, rows.data?.completions ?? []);
  // Only who the material is for; the Owner writes and approves the rules, so nothing is asked of them.
  const mine = (m: Material) => !!m.use?.learn;
  const editable = (m: Material) => !!m.use?.can_edit && can(access, "content.manage", m.store_id);
  const readersOf = (m: Material) => readers.data?.find((r) => r.material_id === m.id)?.people;
  const published = materials.filter(mine).length;
  const categoryOf = (m: Material) =>
    m.category_id
      ? rows.data?.categories.find((c) => c.id === m.category_id)?.name
      : "Chưa phân loại";
  return (
    <>
      <PageHeader
        title="Đào tạo"
        desc="Tài liệu nhân viên cần đọc và học"
        action={manage && <Button onClick={() => setEdit(null)}>Thêm tài liệu</Button>}
      />
      <PickStoreNotice what="thêm tài liệu và danh mục đào tạo" />
      <Tabs
        activationMode="manual"
        value={search.tab === "history" ? "history" : "library"}
        onValueChange={(tab) => void navigate({ search: (prev) => ({ ...prev, tab }) })}
      >
        <TabsList className="mb-4">
          <TabsTrigger value="library">Tài liệu</TabsTrigger>
          <TabsTrigger value="history">Bài đã học</TabsTrigger>
        </TabsList>
      </Tabs>
      {search.tab !== "history" && (
        <>
          <div
            className={`mb-4 grid gap-2 sm:gap-3 ${sees ? "grid-cols-2 sm:grid-cols-3" : "sm:grid-cols-2"}`}
          >
            <Input
              className={sees ? "col-span-2 sm:col-span-1" : ""}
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
            {sees && (
              <select
                aria-label="Lọc trạng thái tài liệu"
                className="h-10 rounded-md border bg-background px-3"
                value={search.status ?? ""}
                onChange={(e) => {
                  void navigate({
                    search: (prev) => ({ ...prev, status: e.target.value, page: 1 }),
                  });
                }}
              >
                <option value="">Tất cả trạng thái</option>
                {Object.entries(statuses).map(([k, v]) => (
                  <option key={k} value={k}>
                    {k === "archived" ? "Ngừng dùng / đã xóa" : v}
                  </option>
                ))}
              </select>
            )}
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
              {rows.data?.categories
                .filter((c) => !c.is_archived || c.id === search.category)
                .map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.name}
                    {c.is_archived ? " (ngừng dùng)" : ""}
                  </option>
                ))}
            </select>
          </div>
          {readers.error && (
            <LoadError text={readers.error.message} onRetry={() => void readers.refetch()} />
          )}
          {rows.data && !access?.owner && published > 0 && (
            <p className="mb-3 text-sm">
              Bạn đã học{" "}
              <b>
                {done}/{published}
              </b>{" "}
              tài liệu.
            </p>
          )}
        </>
      )}
      <OperationError error={approve.error || copy.error} />
      {rows.isPending ? (
        <p role="status">Đang tải…</p>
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
                  Học xong lúc {new Date(h.completed_at).toLocaleString("vi-VN")}
                </p>
                <p className="mt-2 whitespace-pre-wrap text-sm">{h.material_snapshot.body}</p>
                {h.material_snapshot.attachment_paths.map((path) => (
                  <PrivateFile key={path} path={path} />
                ))}
              </article>
            ))
          ) : (
            <p className="rounded-xl border p-8 text-center text-muted-foreground">
              Bạn chưa học xong bài nào.
            </p>
          )}
        </div>
      ) : (
        <>
          <div className="grid gap-4 md:grid-cols-2 xl:grid-cols-3">
            {materials.map((m) => (
              <article
                key={m.id}
                className="flex flex-col gap-2 rounded-xl border bg-card p-4"
                data-jump={m === first ? "training" : undefined}
              >
                <div className="flex items-start justify-between gap-3">
                  <h2 className="font-semibold">{m.title}</h2>
                  {/* In use is the normal case and needs no mark. */}
                  {mine(m) ? (
                    <span
                      className={`shrink-0 rounded-full px-2.5 py-1 text-xs font-medium ${learned(m) ? "bg-green-100 text-green-900" : "bg-amber-100 text-amber-900"}`}
                    >
                      {learned(m) ? "Đã học" : "Chưa học"}
                    </span>
                  ) : (
                    m.status !== "published" && (
                      <span className="shrink-0 rounded-full bg-muted px-2.5 py-1 text-xs font-medium">
                        {statuses[m.status]}
                      </span>
                    )
                  )}
                </div>
                {m.description && <p className="text-sm text-muted-foreground">{m.description}</p>}
                <p className="text-sm text-muted-foreground">
                  {[
                    sees &&
                      !!m.use?.stores.length &&
                      `Dùng ở: ${m.use.stores.map((s) => s.name).join(", ")}`,
                    categoryOf(m),
                  ]
                    .filter(Boolean)
                    .join(" · ")}
                </p>
                <div className="mt-auto flex flex-wrap gap-2">
                  <Button
                    variant={mine(m) && !learned(m) ? "default" : "outline"}
                    onClick={() => setDetail(m)}
                  >
                    Đọc tài liệu
                  </Button>
                  {readersOf(m) && <ReadersButton title={m.title} people={readersOf(m)!} />}
                  {editable(m) && (
                    <Button variant="ghost" onClick={() => setEdit(m)}>
                      Chỉnh sửa
                    </Button>
                  )}
                  {copyTo(m) && (
                    <Button
                      variant="ghost"
                      disabled={copy.isPending}
                      onClick={() => copy.mutate({ id: m.id, store_id: copyTo(m)! })}
                    >
                      {copy.isPending && copy.variables?.id === m.id ? "Đang chép…" : "Sao chép"}
                    </Button>
                  )}
                  {m.status !== "archived" && editable(m) && <DeleteMaterial m={m} />}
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
                  <p className="text-xs text-muted-foreground">Đang chờ Owner duyệt.</p>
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
                    {m.review_note ? ` · Lý do: ${m.review_note}` : ""}. Bấm “Chỉnh sửa” để sửa rồi
                    gửi duyệt lại.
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
              <div className="flex items-center justify-between gap-3">
                <h2 className="font-semibold">Danh mục tài liệu</h2>
                <Button variant="outline" onClick={() => setCategory(null)}>
                  Thêm danh mục
                </Button>
              </div>
              {ownCategories
                .filter((c) => !c.is_archived)
                .map((c) => (
                  <CategoryRow key={c.id} c={c} onEdit={() => setCategory(c)} />
                ))}
              {ownCategories.some((c) => c.is_archived) && (
                <details className="text-sm">
                  <summary className="cursor-pointer text-muted-foreground">
                    Danh mục đã xóa ({ownCategories.filter((c) => c.is_archived).length})
                  </summary>
                  <div className="mt-2 space-y-2">
                    {ownCategories
                      .filter((c) => c.is_archived)
                      .map((c) => (
                        <CategoryRow key={c.id} c={c} onEdit={() => setCategory(c)} />
                      ))}
                  </div>
                </details>
              )}
            </section>
          )}
        </>
      )}
      {edit !== undefined && (
        <MaterialForm
          material={edit}
          storeId={edit?.store_id ?? store}
          categories={rows.data?.categories ?? []}
          copied={copied}
          viewing={store}
          onClose={() => {
            setEdit(undefined);
            setCopied(undefined);
          }}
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

/** Switches the material off, so what people have already learned stays in "Bài đã học". */
export function DeleteMaterial({ m }: { m: Material }) {
  const save = useServerFn(saveMaterial);
  const del = useOperationalWrite((d: Material) =>
    save({ data: { ...d, status: "archived", expected_revision: d.revision } }),
  );
  return (
    <>
      <ConfirmButton
        label="Xóa"
        title={`Xóa tài liệu “${m.title}”?`}
        variant="ghost"
        disabled={del.isPending}
        onConfirm={() => del.mutate(m)}
      >
        <p>Tài liệu sẽ không còn trong danh sách và nhân viên không thấy nữa.</p>
        {(m.use?.stores.length ?? 0) > 1 && (
          <p>
            Bài này đang dùng ở {m.use!.stores.map((s) => s.name).join(" và ")}, xóa là mất ở tất
            cả. Chỉ muốn bỏ ở một cửa hàng: bấm “Chỉnh sửa” rồi bỏ tích cửa hàng đó.
          </p>
        )}
        <p>
          Muốn lấy lại: chọn lọc trạng thái “Ngừng dùng / đã xóa”, bấm “Chỉnh sửa” rồi đổi trạng
          thái.
        </p>
      </ConfirmButton>
      <OperationError error={del.error} />
    </>
  );
}

function CategoryRow({ c, onEdit }: { c: Category; onEdit: () => void }) {
  const save = useServerFn(saveCategory);
  const write = useOperationalWrite((is_archived: boolean) =>
    save({ data: { id: c.id, store_id: c.store_id, name: c.name, is_archived } }),
  );
  return (
    <div className="flex flex-wrap items-center justify-between gap-2 rounded-lg border p-3">
      <span>{c.name}</span>
      <div className="flex gap-2">
        {c.is_archived ? (
          <Button variant="ghost" disabled={write.isPending} onClick={() => write.mutate(false)}>
            Dùng lại
          </Button>
        ) : (
          <>
            <Button variant="ghost" onClick={onEdit}>
              Sửa danh mục
            </Button>
            <ConfirmButton
              label="Xóa"
              title={`Xóa danh mục “${c.name}”?`}
              variant="ghost"
              disabled={write.isPending}
              onConfirm={() => write.mutate(true)}
            >
              <p>Danh mục sẽ không còn để chọn. Các tài liệu trong danh mục vẫn giữ nguyên.</p>
            </ConfirmButton>
          </>
        )}
      </div>
      <OperationError error={write.error} />
    </div>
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
          Yêu cầu sửa lại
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
