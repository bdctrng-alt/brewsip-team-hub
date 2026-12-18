import { createFileRoute } from "@tanstack/react-router";
import { useState } from "react";
import { dots } from "@/lib/revenue";
import { z } from "zod";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import {
  cancelRaise,
  decideRaise,
  listRaiseCandidates,
  listRaiseProposals,
  proposeRaise,
  resubmitRaise,
} from "@/lib/raise.functions";
import {
  RAISE_STATUS,
  ROLE_LABEL,
  canDecideRaise,
  canUseRaises,
  formatVnd,
  raisePercent,
  type RaiseCandidate,
  type RaiseFacts,
  type RaiseProposal,
} from "@/lib/raise";
import { PageHeader } from "@/components/AppShell";
import { PersonName } from "@/components/PersonName";
import { useStore } from "@/components/StoreContext";
import { useAuth } from "@/components/AuthProvider";
import { Input } from "@/components/ui/input";
import { Textarea } from "@/components/ui/textarea";
import { Label } from "@/components/ui/label";
import { Button } from "@/components/ui/button";

export const Route = createFileRoute("/_authenticated/xet-tang-luong")({
  validateSearch: z.object({
    status: z
      .enum(["", "pending", "changes_requested", "approved", "rejected", "cancelled"])
      .default("")
      .catch(""),
    page: z.number().default(1).catch(1),
  }),
  head: () => ({
    meta: [
      { title: "Xét tăng lương — Brewsip Staff" },
      { name: "description", content: "Xét tăng lương · Hệ thống quản lý nhân sự Brewsip Coffee" },
      { property: "og:title", content: "Xét tăng lương — Brewsip Staff" },
      {
        property: "og:description",
        content: "Xét tăng lương · Hệ thống quản lý nhân sự Brewsip Coffee",
      },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: Raises,
});

function useRaiseWrite<T>(action: (d: T) => Promise<unknown>, onSaved?: () => void) {
  const client = useQueryClient();
  const [error, setError] = useState("");
  const m = useMutation({
    mutationFn: async (d: T) => {
      try {
        await action(d);
        return "";
      } catch (e) {
        return e instanceof Error ? e.message : "Không lưu được dữ liệu.";
      }
    },
    onSuccess: async (err) => {
      setError(err);
      if (err) return;
      // L3: every list that shows pay or proposals refreshes at once, no reload needed.
      await Promise.all(
        ["v1-raises", "v1-employees", "v1-my-pay", "v1-compensation"].map((k) =>
          client.invalidateQueries({ queryKey: [k] }),
        ),
      );
      onSaved?.();
    },
  });
  return { ...m, error };
}

export function Facts({ f }: { f: RaiseFacts }) {
  return (
    <dl className="grid gap-2 text-sm sm:grid-cols-2">
      <div>
        <dt className="text-muted-foreground">Thâm niên</dt>
        <dd>{f.months_worked === null ? "Chưa có ngày vào làm" : `${f.months_worked} tháng`}</dd>
      </div>
      <div>
        <dt className="text-muted-foreground">Lần tăng lương gần nhất</dt>
        <dd>
          {f.last_raise_date ? new Date(f.last_raise_date).toLocaleDateString("vi-VN") : "Chưa có"}
        </dd>
      </div>
      <div>
        <dt className="text-muted-foreground">Đào tạo đã hoàn thành</dt>
        <dd>
          {f.training_completed ?? 0}/{f.training_assigned ?? 0} tài liệu
        </dd>
      </div>
      <div>
        <dt className="text-muted-foreground">Mục checklist đã làm (90 ngày)</dt>
        <dd>{f.checklist_contributions_90d ?? 0}</dd>
      </div>
      <div className="sm:col-span-2">
        <dt className="text-muted-foreground">Đánh giá tháng gần nhất</dt>
        <dd className="whitespace-pre-wrap">
          {f.latest_review ? `${f.latest_review.month}: ${f.latest_review.note}` : "Chưa có"}
        </dd>
      </div>
    </dl>
  );
}

function Pay({ base, hourly }: { base: number | null; hourly: number | null }) {
  return (
    <span>
      {hourly !== null && `${formatVnd(hourly)}/giờ`}
      {hourly !== null && base !== null && " · "}
      {base !== null && `${formatVnd(base)}/tháng`}
      {hourly === null && base === null && "—"}
    </span>
  );
}

function ProposeForm({ c, onDone }: { c: RaiseCandidate; onDone: () => void }) {
  const action = useServerFn(proposeRaise);
  const [hourly, setHourly] = useState("");
  const [base, setBase] = useState("");
  const [reason, setReason] = useState("");
  const m = useRaiseWrite((data: Parameters<typeof action>[0]["data"]) => action({ data }), onDone);
  const num = (v: string) => (v.trim() === "" ? null : Number(v.replace(/\D/g, "")));
  return (
    <form
      className="mt-3 space-y-3 rounded-lg border p-4"
      onSubmit={(e) => {
        e.preventDefault();
        m.mutate({
          employee_id: c.employee_id,
          proposed_hourly_rate: num(hourly),
          proposed_base_salary: num(base),
          reason,
        });
      }}
    >
      {c.pay_visible && (
        <p className="text-sm">
          Lương hiện tại: <Pay base={c.base_salary} hourly={c.hourly_rate} />
        </p>
      )}
      <div className="grid gap-3 sm:grid-cols-2">
        <div>
          <Label htmlFor={`h-${c.employee_id}`}>Lương theo giờ đề xuất (đ)</Label>
          <Input
            id={`h-${c.employee_id}`}
            inputMode="numeric"
            value={hourly}
            onChange={(e) => setHourly(dots(e.target.value))}
          />
        </div>
        <div>
          <Label htmlFor={`b-${c.employee_id}`}>Lương tháng đề xuất (đ)</Label>
          <Input
            id={`b-${c.employee_id}`}
            inputMode="numeric"
            value={base}
            onChange={(e) => setBase(dots(e.target.value))}
          />
        </div>
      </div>
      <Label htmlFor={`r-${c.employee_id}`}>Lý do đề xuất</Label>
      <Textarea
        id={`r-${c.employee_id}`}
        required
        maxLength={2000}
        value={reason}
        onChange={(e) => setReason(e.target.value)}
      />
      {m.error && <p role="alert">{m.error}</p>}
      <div className="flex gap-2">
        <Button disabled={m.isPending || (!hourly.trim() && !base.trim())}>Gửi đề xuất</Button>
        <Button variant="outline" type="button" onClick={onDone}>
          Hủy
        </Button>
      </div>
    </form>
  );
}

function DecideForm({ p, onDone }: { p: RaiseProposal; onDone: () => void }) {
  const action = useServerFn(decideRaise);
  const [note, setNote] = useState("");
  const [date, setDate] = useState("");
  const m = useRaiseWrite((data: Parameters<typeof action>[0]["data"]) => action({ data }), onDone);
  return (
    <div className="mt-3 space-y-3 rounded-lg border p-4">
      <Label htmlFor={`d-${p.id}`}>Áp dụng từ ngày (để trống = hôm nay)</Label>
      <Input
        id={`d-${p.id}`}
        type="date"
        className="w-auto"
        value={date}
        onChange={(e) => setDate(e.target.value)}
      />
      <Label htmlFor={`n-${p.id}`}>Lý do (bắt buộc khi từ chối hoặc yêu cầu chỉnh sửa)</Label>
      <Textarea
        id={`n-${p.id}`}
        maxLength={2000}
        value={note}
        onChange={(e) => setNote(e.target.value)}
      />
      {m.error && <p role="alert">{m.error}</p>}
      <div className="flex flex-wrap gap-2">
        <Button
          disabled={m.isPending}
          onClick={() => m.mutate({ id: p.id, action: "approve", note, effective_date: date })}
        >
          Duyệt và cập nhật lương
        </Button>
        <Button
          variant="outline"
          disabled={m.isPending || !note.trim()}
          onClick={() =>
            m.mutate({ id: p.id, action: "request_changes", note, effective_date: "" })
          }
        >
          Yêu cầu chỉnh sửa
        </Button>
        <Button
          variant="outline"
          disabled={m.isPending || !note.trim()}
          onClick={() => m.mutate({ id: p.id, action: "reject", note, effective_date: "" })}
        >
          Từ chối
        </Button>
      </div>
    </div>
  );
}

/** N2: the proposer edits a returned proposal and sends it again. */
function ResubmitForm({ p, onDone }: { p: RaiseProposal; onDone: () => void }) {
  const action = useServerFn(resubmitRaise);
  const [hourly, setHourly] = useState(
    p.proposed_hourly_rate === null ? "" : dots(String(p.proposed_hourly_rate)),
  );
  const [base, setBase] = useState(
    p.proposed_base_salary === null ? "" : dots(String(p.proposed_base_salary)),
  );
  const [reason, setReason] = useState(p.reason);
  const m = useRaiseWrite((data: Parameters<typeof action>[0]["data"]) => action({ data }), onDone);
  const num = (v: string) => (v.trim() === "" ? null : Number(v.replace(/\D/g, "")));
  return (
    <form
      className="mt-3 space-y-3 rounded-lg border p-4"
      onSubmit={(e) => {
        e.preventDefault();
        m.mutate({
          id: p.id,
          proposed_hourly_rate: num(hourly),
          proposed_base_salary: num(base),
          reason,
        });
      }}
    >
      <div className="grid gap-3 sm:grid-cols-2">
        <div>
          <Label htmlFor={`rh-${p.id}`}>Lương theo giờ đề xuất (đ)</Label>
          <Input
            id={`rh-${p.id}`}
            inputMode="numeric"
            value={hourly}
            onChange={(e) => setHourly(dots(e.target.value))}
          />
        </div>
        <div>
          <Label htmlFor={`rb-${p.id}`}>Lương tháng đề xuất (đ)</Label>
          <Input
            id={`rb-${p.id}`}
            inputMode="numeric"
            value={base}
            onChange={(e) => setBase(dots(e.target.value))}
          />
        </div>
      </div>
      <Label htmlFor={`rr-${p.id}`}>Lý do đề xuất</Label>
      <Textarea
        id={`rr-${p.id}`}
        required
        maxLength={2000}
        value={reason}
        onChange={(e) => setReason(e.target.value)}
      />
      {m.error && <p role="alert">{m.error}</p>}
      <div className="flex gap-2">
        <Button disabled={m.isPending}>Gửi lại để duyệt</Button>
        <Button variant="outline" type="button" onClick={onDone}>
          Đóng
        </Button>
      </div>
    </form>
  );
}

function Raises() {
  const { access } = useAuth();
  const { store } = useStore();
  const s = Route.useSearch();
  const navigate = Route.useNavigate();
  const storeArg = store && store !== "all" ? { store } : {};
  const fetchCandidates = useServerFn(listRaiseCandidates);
  const fetchProposals = useServerFn(listRaiseProposals);
  const cancelFn = useServerFn(cancelRaise);
  const [proposing, setProposing] = useState("");
  const [deciding, setDeciding] = useState("");
  const [editing, setEditing] = useState("");
  const allowed = canUseRaises(access);
  const owner = !!access?.owner;
  const decider = canDecideRaise(access);
  const candidates = useQuery({
    queryKey: ["v1-raises", "candidates", access?.userId, store],
    queryFn: () => fetchCandidates({ data: storeArg }),
    enabled: allowed && !!store,
    retry: false,
    // L3: the proposer's and the approver's screens stay in sync without a reload.
    refetchInterval: 15_000,
  });
  const proposals = useQuery({
    queryKey: ["v1-raises", "proposals", access?.userId, store, s],
    queryFn: () =>
      fetchProposals({
        data: { ...storeArg, ...(s.status ? { status: s.status } : {}), page: Math.max(1, s.page) },
      }),
    enabled: allowed && !!store,
    retry: false,
    refetchInterval: 15_000,
  });
  const cancel = useRaiseWrite((id: string) => cancelFn({ data: { id } }));
  if (!allowed)
    return (
      <>
        <PageHeader title="Xét tăng lương" desc="Đề xuất và phê duyệt tăng lương" />
        <p className="rounded-xl border p-8 text-center text-muted-foreground">
          Bạn không có quyền vào trang này.
        </p>
      </>
    );
  const storeName = (id: string) => access?.stores.find((t) => t.id === id)?.store_name ?? "";
  return (
    <>
      <PageHeader
        title="Xét tăng lương"
        desc={
          decider
            ? "Duyệt đề xuất tăng lương · lương mới chỉ được lưu khi đề xuất được duyệt"
            : "Đề xuất tăng lương cho nhân viên cửa hàng · Owner hoặc Partner của cửa hàng sẽ duyệt"
        }
      />
      <p className="mb-4 rounded-lg bg-muted p-3 text-sm">
        Vi phạm không được dùng để xét lương; vi phạm chỉ ảnh hưởng điểm KPI.
      </p>

      <h2 className="mb-2 text-lg font-semibold">Đề xuất</h2>
      <div className="mb-3 flex flex-wrap gap-2">
        {(["", "pending", "changes_requested", "approved", "rejected", "cancelled"] as const).map(
          (st) => (
            <Button
              key={st || "all"}
              size="sm"
              variant={s.status === st ? "default" : "outline"}
              onClick={() => navigate({ search: { status: st, page: 1 } })}
            >
              {st ? RAISE_STATUS[st] : "Tất cả"}
            </Button>
          ),
        )}
      </div>
      {proposals.isPending && <p role="status">Đang tải đề xuất…</p>}
      {proposals.error && (
        <div role="alert">
          {proposals.error.message}{" "}
          <Button variant="outline" onClick={() => proposals.refetch()}>
            Thử lại
          </Button>
        </div>
      )}
      <section className="mb-8 space-y-4">
        {proposals.data?.proposals.map((p) => {
          const pct = raisePercent(p.current_hourly_rate, p.proposed_hourly_rate);
          return (
            <article key={p.id} className="rounded-xl border bg-card p-5">
              <h3 className="font-semibold">
                {p.employee_name} · {storeName(p.store_id)} · {RAISE_STATUS[p.status]}
              </h3>
              <p className="my-1 text-sm">
                Đề xuất:{" "}
                {p.pay_visible === false ? (
                  <span className="text-muted-foreground">ẩn (bạn không có quyền xem lương)</span>
                ) : (
                  <Pay base={p.proposed_base_salary} hourly={p.proposed_hourly_rate} />
                )}
                {(p.current_hourly_rate !== null || p.current_base_salary !== null) && (
                  <>
                    {" "}
                    · Trước đó: <Pay base={p.current_base_salary} hourly={p.current_hourly_rate} />
                    {pct !== null && ` (${pct > 0 ? "+" : ""}${pct}%)`}
                  </>
                )}
              </p>
              <p className="mb-2 text-xs text-muted-foreground">
                Người đề xuất {p.proposed_by_name ?? <PersonName id={p.proposed_by} />} ·{" "}
                {new Date(p.created_at).toLocaleString("vi-VN")}
              </p>
              <p className="mb-3 whitespace-pre-wrap text-sm">{p.reason}</p>
              <Facts f={p.facts} />
              {p.status !== "pending" && p.decided_at && (
                <p className="mt-3 text-xs text-muted-foreground">
                  {RAISE_STATUS[p.status]} bởi{" "}
                  {p.decided_by_name ?? (p.decided_by ? <PersonName id={p.decided_by} /> : "—")}
                  {p.decided_role
                    ? ` (${ROLE_LABEL[p.decided_role] ?? p.decided_role})`
                    : ""} · {new Date(p.decided_at).toLocaleString("vi-VN")}
                  {p.effective_date &&
                    ` · áp dụng từ ${new Date(p.effective_date).toLocaleDateString("vi-VN")}`}
                  {p.decision_note && ` · ${p.decision_note}`}
                </p>
              )}
              {p.status === "pending" && p.decision_note && (
                <p className="mt-2 text-xs text-muted-foreground">
                  Lần trước được yêu cầu chỉnh sửa: {p.decision_note}
                </p>
              )}
              {(p.status === "pending" || p.status === "changes_requested") && (
                <div className="mt-3 flex flex-wrap gap-2">
                  {p.status === "changes_requested" &&
                    p.proposed_by === access?.userId &&
                    editing !== p.id && (
                      <Button size="sm" onClick={() => setEditing(p.id)}>
                        Sửa và gửi lại
                      </Button>
                    )}
                  {p.can_decide && deciding !== p.id && (
                    <Button size="sm" onClick={() => setDeciding(p.id)}>
                      Xem xét và quyết định
                    </Button>
                  )}
                  {(owner || p.proposed_by === access?.userId) && (
                    <Button
                      size="sm"
                      variant="outline"
                      disabled={cancel.isPending}
                      onClick={() => cancel.mutate(p.id)}
                    >
                      Hủy đề xuất
                    </Button>
                  )}
                </div>
              )}
              {p.can_decide && deciding === p.id && (
                <DecideForm p={p} onDone={() => setDeciding("")} />
              )}
              {editing === p.id && <ResubmitForm p={p} onDone={() => setEditing("")} />}
            </article>
          );
        })}
        {cancel.error && <p role="alert">{cancel.error}</p>}
        {proposals.data && !proposals.data.proposals.length && (
          <p className="rounded-xl border p-8 text-center text-muted-foreground">
            Chưa có đề xuất nào.
          </p>
        )}
        {proposals.data && proposals.data.count > 20 && (
          <div className="flex items-center gap-3">
            <Button
              variant="outline"
              disabled={s.page <= 1}
              onClick={() => navigate({ search: (q) => ({ ...q, page: Math.max(1, q.page - 1) }) })}
            >
              Trang trước
            </Button>
            <span className="text-sm">
              Trang {s.page} · {proposals.data.count} đề xuất
            </span>
            <Button
              variant="outline"
              disabled={s.page * 20 >= proposals.data.count}
              onClick={() => navigate({ search: (q) => ({ ...q, page: q.page + 1 }) })}
            >
              Trang sau
            </Button>
          </div>
        )}
      </section>

      <h2 className="mb-2 text-lg font-semibold">Nhân viên có thể đề xuất</h2>
      {candidates.isPending && <p role="status">Đang tải nhân viên…</p>}
      {candidates.error && <p role="alert">{candidates.error.message}</p>}
      <section className="space-y-3">
        {candidates.data?.map((c) => (
          <article key={c.employee_id} className="rounded-xl border bg-card p-5">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <h3 className="font-semibold">
                {c.full_name} · {c.employee_code} · {storeName(c.store_id)}
              </h3>
              {c.pending_id ? (
                <span className="text-sm text-muted-foreground">Đang có đề xuất mở</span>
              ) : (
                proposing !== c.employee_id && (
                  <Button size="sm" onClick={() => setProposing(c.employee_id)}>
                    Đề xuất tăng lương
                  </Button>
                )
              )}
            </div>
            <div className="mt-2">
              <Facts f={c.facts} />
            </div>
            {proposing === c.employee_id && <ProposeForm c={c} onDone={() => setProposing("")} />}
          </article>
        ))}
        {candidates.data && !candidates.data.length && (
          <p className="rounded-xl border p-8 text-center text-muted-foreground">
            Không có nhân viên đang làm việc trong cửa hàng đã chọn.
          </p>
        )}
      </section>
    </>
  );
}
