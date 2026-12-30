import { PersonName } from "@/components/PersonName";
import { createFileRoute } from "@tanstack/react-router";
import { useState } from "react";
import { z } from "zod";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { listReviews, saveReview } from "@/lib/performance.functions";
import { localDate, type Review } from "@/lib/performance";
import { can } from "@/lib/access";
import { PageHeader } from "@/components/AppShell";
import { useStore } from "@/components/StoreContext";
import { useAuth } from "@/components/AuthProvider";
import { Input } from "@/components/ui/input";
import { Textarea } from "@/components/ui/textarea";
import { Label } from "@/components/ui/label";
import { Button } from "@/components/ui/button";
import { MetricCards, usePerformanceWrite, EmployeeSelect } from "@/components/PerformanceUI";

export const Route = createFileRoute("/_authenticated/lich-su-danh-gia")({
  validateSearch: z.object({
    month: z.string().default("").catch(""),
    employee: z.string().default("").catch(""),
    page: z.number().default(1).catch(1),
  }),
  head: () => ({
    meta: [
      { title: "Lịch sử đánh giá — Brewsip Staff" },
      {
        name: "description",
        content: "Lịch sử đánh giá · Hệ thống quản lý nhân sự Brewsip Coffee",
      },
      { property: "og:title", content: "Lịch sử đánh giá — Brewsip Staff" },
      {
        property: "og:description",
        content: "Lịch sử đánh giá · Hệ thống quản lý nhân sự Brewsip Coffee",
      },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: Reviews,
});

function Reviews() {
  const { access } = useAuth();
  const { store } = useStore();
  const s = Route.useSearch();
  const navigate = Route.useNavigate();
  const month = /^\d{4}-(0[1-9]|1[0-2])$/.test(s.month) ? s.month : localDate().slice(0, 7);
  const fetch = useServerFn(listReviews);
  const [editing, setEditing] = useState<Review | null>(null);
  const [show, setShow] = useState(false);
  const [employee, setEmployee] = useState("");
  const [note, setNote] = useState("");
  const [reason, setReason] = useState("");
  const q = useQuery({
    queryKey: ["v1-reviews", access?.userId, store, s, month],
    queryFn: () =>
      fetch({
        data: {
          ...(store !== "all" ? { store } : {}),
          ...(s.employee ? { employee: s.employee } : {}),
          month,
          page: Math.max(1, s.page),
        },
      }),
    enabled: !!access && !!store,
    retry: false,
  });
  const action = useServerFn(saveReview);
  const m = usePerformanceWrite(
    (data: Parameters<typeof action>[0]["data"]) => action({ data }),
    () => {
      setShow(false);
      setEditing(null);
      setNote("");
      setReason("");
    },
  );
  return (
    <>
      <PageHeader
        title="Lịch sử đánh giá"
        desc="Nhận xét hằng tháng của quản lý về từng nhân viên"
      />
      <div className="mb-4 flex flex-wrap gap-3">
        <Input
          className="w-auto"
          aria-label="Tháng đánh giá"
          type="month"
          value={month}
          onChange={(e) => navigate({ search: (p) => ({ ...p, month: e.target.value, page: 1 }) })}
        />
        <EmployeeSelect
          label="Nhân viên đánh giá"
          value={s.employee}
          onChange={(v) => navigate({ search: (p) => ({ ...p, employee: v, page: 1 }) })}
        />
        {(access?.owner || (store !== "all" && can(access, "employees.manage", store))) && (
          <Button
            onClick={() => {
              setShow(true);
              setEditing(null);
              setEmployee("");
              setNote("");
              setReason("");
            }}
          >
            Viết đánh giá
          </Button>
        )}
      </div>
      {show && (
        <form
          className="mb-5 space-y-3 rounded-xl border bg-card p-5"
          onSubmit={(e) => {
            e.preventDefault();
            m.mutate({
              employee_id: employee,
              month,
              note,
              supersedes: editing?.id ?? null,
              correction_reason: reason,
            });
          }}
        >
          <h2 className="font-semibold">{editing ? "Sửa đánh giá" : "Đánh giá nhân viên"}</h2>
          <EmployeeSelect
            label="Chọn nhân viên"
            value={employee}
            disabled={!!editing}
            required
            onChange={setEmployee}
          />
          <p className="text-xs text-muted-foreground">
            Số liệu của tháng sẽ được lưu kèm khi bấm Lưu. Sửa sau vẫn giữ bản cũ.
          </p>
          <Label htmlFor="review-note">Nhận xét</Label>
          <Textarea
            id="review-note"
            required
            maxLength={4000}
            value={note}
            onChange={(e) => setNote(e.target.value)}
          />
          {editing && (
            <>
              <Label htmlFor="review-reason">Vì sao sửa?</Label>
              <Input
                id="review-reason"
                required
                value={reason}
                onChange={(e) => setReason(e.target.value)}
              />
            </>
          )}
          {m.error && <p role="alert">{m.error}</p>}
          <div className="flex gap-2">
            <Button disabled={m.isPending}>Lưu đánh giá</Button>
            <Button variant="outline" type="button" onClick={() => setShow(false)}>
              Hủy
            </Button>
          </div>
        </form>
      )}
      {q.isPending && <p role="status">Đang tải…</p>}
      {q.error && (
        <div role="alert">
          {q.error.message}
          <Button variant="outline" onClick={() => q.refetch()}>
            Thử lại
          </Button>
        </div>
      )}
      <section className="space-y-4">
        {q.data?.reviews.map((r) => (
          <article key={r.id} className="rounded-xl border bg-card p-4">
            <h2 className="font-semibold">
              {r.employee_name ?? r.employee_id} · Tháng {r.month.split("-").reverse().join("/")}
              {r.revision > 1 ? ` · đã sửa ${r.revision - 1} lần` : ""}
            </h2>
            <p className="my-2 text-xs text-muted-foreground">
              {access?.stores.find((t) => t.id === r.store_id)?.store_name ?? r.store_id} · Người
              viết <PersonName id={r.reviewer_id} /> ·{" "}
              {new Date(r.created_at).toLocaleString("vi-VN")}
            </p>
            <MetricCards m={r.metrics} />
            <p className="my-3 whitespace-pre-wrap text-sm">{r.note}</p>
            {r.supersedes && (
              <p className="text-xs text-muted-foreground">Lý do sửa: {r.correction_reason}</p>
            )}
            {can(access, "employees.manage", r.store_id) && (
              <Button
                variant="outline"
                size="sm"
                onClick={() => {
                  setEditing(r);
                  setEmployee(r.employee_id);
                  setNote(r.note);
                  setReason("");
                  setShow(true);
                }}
              >
                Sửa đánh giá
              </Button>
            )}
          </article>
        ))}
        {q.data && !q.data.reviews.length && (
          <p className="rounded-xl border p-8 text-center text-muted-foreground">
            Tháng này chưa có đánh giá nào.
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
          Trang {s.page} · {q.data?.count ?? 0} đánh giá
        </span>
        <Button
          variant="outline"
          disabled={s.page * 20 >= (q.data?.count ?? 0)}
          onClick={() => navigate({ search: (p) => ({ ...p, page: p.page + 1 }) })}
        >
          Trang sau
        </Button>
      </div>
      <p className="mt-4 text-xs text-muted-foreground">
        Đánh giá đã lưu không xóa được, chỉ sửa được.
      </p>
    </>
  );
}
