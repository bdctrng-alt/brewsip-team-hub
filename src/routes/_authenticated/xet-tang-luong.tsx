import { createFileRoute } from "@tanstack/react-router";
import { useState, type ReactNode } from "react";
import { ChevronDown } from "lucide-react";
import { dots } from "@/lib/revenue";
import { z } from "zod";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import {
  cancelRaise,
  decideRaise,
  listRaiseCandidates,
  listRaiseProposals,
  listRaiseSuggestions,
  proposeRaise,
  proposeRaiseAdd,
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
import { suggestedPay, suggestedReason, type Suggestion } from "@/lib/raise-suggest";
import { RaiseSettingsCard, SuggestionBox, SuggestionLine } from "@/components/RaiseSuggestion";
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
    <dl className="grid gap-1.5 text-sm sm:grid-cols-2 sm:gap-2 [&>div]:flex [&>div]:justify-between [&>div]:gap-3 sm:[&>div]:block">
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
        <dt className="text-muted-foreground">Bài đào tạo đã học xong</dt>
        <dd>
          {f.training_completed ?? 0}/{f.training_assigned ?? 0} tài liệu
        </dd>
      </div>
      <div>
        <dt className="text-muted-foreground">Việc checklist đã làm (3 tháng qua)</dt>
        <dd>{f.checklist_contributions_90d ?? 0}</dd>
      </div>
      <div className="!block sm:col-span-2">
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

function ProposeForm({
  c,
  s,
  onDone,
}: {
  c: RaiseCandidate;
  s: Suggestion | undefined;
  onDone: () => void;
}) {
  const action = useServerFn(proposeRaise);
  // Pre-filled from the suggestion; everything stays editable.
  const start = s ? suggestedPay(s, c.hourly_rate, c.base_salary) : { hourly: null, base: null };
  const [hourly, setHourly] = useState(start.hourly === null ? "" : dots(String(start.hourly)));
  const [base, setBase] = useState(start.base === null ? "" : dots(String(start.base)));
  const [reason, setReason] = useState(s ? suggestedReason(s) : "");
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
      <p className="text-sm">
        Lương hiện tại: <Pay base={c.base_salary} hourly={c.hourly_rate} />
      </p>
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

/** For someone who may not see the pay: only how much more, the database adds it to the current pay. */
function AddForm({
  employeeId,
  proposalId,
  kind,
  amount,
  text,
  onDone,
}: {
  employeeId: string;
  proposalId: string | null;
  kind: "hourly" | "monthly";
  amount: number | null;
  text: string;
  onDone: () => void;
}) {
  const action = useServerFn(proposeRaiseAdd);
  const hourly = kind === "hourly";
  const [value, setValue] = useState(
    amount === null ? "" : hourly ? dots(String(amount)) : String(amount),
  );
  const [reason, setReason] = useState(text);
  const m = useRaiseWrite((data: Parameters<typeof action>[0]["data"]) => action({ data }), onDone);
  return (
    <form
      className="mt-3 space-y-3 rounded-lg border p-4"
      onSubmit={(e) => {
        e.preventDefault();
        m.mutate({
          employee_id: employeeId,
          id: proposalId,
          hourly_add: hourly ? Number(value.replace(/\D/g, "")) : null,
          base_pct: hourly ? null : Number(value.replace(",", ".")),
          reason,
        });
      }}
    >
      <Label htmlFor={`a-${employeeId}`}>
        {hourly ? "Tăng thêm mỗi giờ (đ)" : "Tăng thêm lương tháng (%)"}
      </Label>
      <Input
        id={`a-${employeeId}`}
        className="max-w-48"
        inputMode="decimal"
        required
        value={value}
        onChange={(e) => setValue(hourly ? dots(e.target.value) : e.target.value)}
      />
      <Label htmlFor={`ar-${employeeId}`}>Lý do đề xuất</Label>
      <Textarea
        id={`ar-${employeeId}`}
        required
        maxLength={2000}
        value={reason}
        onChange={(e) => setReason(e.target.value)}
      />
      {m.error && <p role="alert">{m.error}</p>}
      <div className="flex gap-2">
        <Button disabled={m.isPending || !value.trim()}>
          {proposalId ? "Gửi lại để duyệt" : "Gửi đề xuất"}
        </Button>
        <Button variant="outline" type="button" onClick={onDone}>
          Hủy
        </Button>
      </div>
    </form>
  );
}

function HiddenPayForm({
  id,
  s,
  onDone,
}: {
  id: string;
  s: Suggestion | undefined;
  onDone: () => void;
}) {
  if (!s) return <p className="mt-3 text-sm">Đang tải gợi ý…</p>;
  if (s.pay_kind === "none")
    return (
      <p className="mt-3 text-sm" role="alert">
        Nhân viên này chưa được nhập lương. Nhờ Owner hoặc Partner nhập lương trong Nhân sự trước.
      </p>
    );
  const amount = s.pay_kind === "hourly" ? s.hourly_add : s.base_pct;
  return (
    <AddForm
      employeeId={id}
      proposalId={null}
      kind={s.pay_kind}
      amount={amount ?? null}
      text={suggestedReason(s)}
      onDone={onDone}
    />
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
      <Label htmlFor={`n-${p.id}`}>Ghi chú (bắt buộc nếu từ chối hoặc yêu cầu sửa lại)</Label>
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
          Yêu cầu sửa lại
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

const STATUS_TONE: Record<string, string> = {
  pending: "bg-amber-100 text-amber-900",
  changes_requested: "bg-amber-100 text-amber-900",
  approved: "bg-green-100 text-green-900",
  rejected: "bg-red-100 text-red-900",
};

/** The figures behind a decision: one tap away, so that the list stays a list. */
function Figures({ children }: { children: ReactNode }) {
  return (
    <details className="group">
      <summary className="inline-flex min-h-10 cursor-pointer list-none items-center gap-1.5 text-sm text-primary [&::-webkit-details-marker]:hidden">
        Xem số liệu
        <ChevronDown aria-hidden className="size-4 transition-transform group-open:rotate-180" />
      </summary>
      <div className="space-y-3">{children}</div>
    </details>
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
  const fetchSuggestions = useServerFn(listRaiseSuggestions);
  const cancelFn = useServerFn(cancelRaise);
  const [count, setCount] = useState(4);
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
    // L3: the proposer's and the approver's screens stay in sync when they come back to the tab.
    refetchOnWindowFocus: true,
  });
  const proposals = useQuery({
    queryKey: ["v1-raises", "proposals", access?.userId, store, s],
    queryFn: () =>
      fetchProposals({
        data: { ...storeArg, ...(s.status ? { status: s.status } : {}), page: Math.max(1, s.page) },
      }),
    enabled: allowed && !!store,
    retry: false,
    refetchOnWindowFocus: true,
  });
  // Heavier than the lists (scores of 7 months), so it is not polled.
  const suggestions = useQuery({
    queryKey: ["v1-raises", "suggestions", access?.userId, store],
    queryFn: () => fetchSuggestions({ data: storeArg }),
    enabled: allowed && !!store,
    retry: false,
    staleTime: 5 * 60_000,
  });
  const people = suggestions.data?.people ?? {};
  // Suggested people first, best level on top; the rest keep the alphabetical order.
  const rank = (id: string) =>
    ["excellent", "very_good", "good", "none"].indexOf(people[id]?.level ?? "none");
  const sorted = [...(candidates.data ?? [])].sort(
    (a, b) => rank(a.employee_id) - rank(b.employee_id),
  );
  const first = proposals.data?.proposals.find((p) => p.status === "pending" && p.can_decide);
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
            ? "Duyệt đề xuất tăng lương. Lương mới chỉ đổi khi đã duyệt."
            : "Đề xuất tăng lương cho nhân viên. Owner hoặc Partner sẽ duyệt."
        }
      />
      <p className="mb-4 text-sm text-muted-foreground">
        App chỉ gợi ý. Người đề xuất và người duyệt mới là người quyết định.
      </p>

      <h2 className="mb-2 text-lg font-semibold">Các đề xuất</h2>
      <div className="mb-3 grid grid-cols-3 gap-2 sm:flex">
        {(["", "pending", "changes_requested", "approved", "rejected", "cancelled"] as const).map(
          (st) => (
            <Button
              key={st || "all"}
              className="min-h-11 px-2 sm:px-4"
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
            <article
              key={p.id}
              className="rounded-xl border bg-card p-4"
              data-jump={p === first ? "raise" : undefined}
            >
              <div className="flex items-start justify-between gap-3">
                <h3 className="font-semibold">
                  {p.employee_name}
                  {store === "all" && (
                    <span className="block text-sm font-normal text-muted-foreground">
                      {storeName(p.store_id)}
                    </span>
                  )}
                </h3>
                <span
                  className={`shrink-0 rounded-full px-2.5 py-1 text-xs font-medium ${STATUS_TONE[p.status] ?? "bg-muted"}`}
                >
                  {RAISE_STATUS[p.status]}
                </span>
              </div>
              <p className="my-1 text-sm">
                Đề xuất:{" "}
                {p.facts.add && (
                  <b>
                    tăng thêm{" "}
                    {p.facts.add.hourly !== null
                      ? `${formatVnd(p.facts.add.hourly)}/giờ`
                      : `${p.facts.add.base_pct}% lương tháng`}{" "}
                  </b>
                )}
                {p.pay_visible === false ? (
                  <span className="text-muted-foreground">(bạn không được xem lương)</span>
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
              <Figures>
                <Facts f={p.facts} />
                {p.facts.suggestion && (
                  <SuggestionBox
                    s={p.facts.suggestion}
                    count={p.facts.suggestion.months_used ?? 4}
                  />
                )}
              </Figures>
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
                  Lần trước bị trả lại để sửa: {p.decision_note}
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
                      Duyệt / từ chối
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
              {editing === p.id &&
                (p.facts.add ? (
                  <AddForm
                    employeeId={p.employee_id}
                    proposalId={p.id}
                    kind={p.facts.add.hourly !== null ? "hourly" : "monthly"}
                    amount={p.facts.add.hourly ?? p.facts.add.base_pct}
                    text={p.reason}
                    onDone={() => setEditing("")}
                  />
                ) : (
                  <ResubmitForm p={p} onDone={() => setEditing("")} />
                ))}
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

      <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
        <h2 className="text-lg font-semibold">Đề xuất tăng lương cho ai?</h2>
        <label className="flex items-center gap-2 text-sm">
          Xem số liệu của
          <select
            className="h-9 rounded-md border bg-background px-2"
            value={count}
            onChange={(e) => setCount(Number(e.target.value))}
          >
            {[1, 2, 3, 4, 5, 6].map((n) => (
              <option key={n} value={n}>
                {n} tháng gần nhất
              </option>
            ))}
          </select>
        </label>
      </div>
      {suggestions.error && (
        <p role="alert" className="mb-3">
          {suggestions.error.message}
        </p>
      )}
      {candidates.isPending && <p role="status">Đang tải nhân viên…</p>}
      {candidates.error && <p role="alert">{candidates.error.message}</p>}
      <section className="space-y-3">
        {sorted.map((c) => (
          <article key={c.employee_id} className="rounded-xl border bg-card p-4">
            <div className="mb-2 flex items-center justify-between gap-3">
              <div className="min-w-0">
                <h3 className="font-semibold">{c.full_name}</h3>
                <p className="text-sm text-muted-foreground">
                  {[c.employee_code, store === "all" && storeName(c.store_id)]
                    .filter(Boolean)
                    .join(" · ")}
                </p>
              </div>
              {c.pending_id ? (
                <span className="shrink-0 rounded-full bg-amber-100 px-2.5 py-1 text-xs font-medium text-amber-900">
                  Chờ duyệt
                </span>
              ) : (
                proposing !== c.employee_id && (
                  <Button
                    className="shrink-0"
                    // Only the people the app suggests stand out; ten blue buttons point at nobody.
                    variant={
                      (people[c.employee_id]?.level ?? "none") === "none" ? "outline" : "default"
                    }
                    aria-label={`Đề xuất tăng lương cho ${c.full_name}`}
                    onClick={() => setProposing(c.employee_id)}
                  >
                    Đề xuất
                  </Button>
                )
              )}
            </div>
            {people[c.employee_id] && <SuggestionLine s={people[c.employee_id]!} />}
            <Figures>
              {people[c.employee_id] && (
                <SuggestionBox bare s={people[c.employee_id]!} count={count} />
              )}
              <Facts f={c.facts} />
            </Figures>
            {proposing === c.employee_id &&
              (c.pay_visible ? (
                <ProposeForm c={c} s={people[c.employee_id]} onDone={() => setProposing("")} />
              ) : (
                <HiddenPayForm
                  id={c.employee_id}
                  s={people[c.employee_id]}
                  onDone={() => setProposing("")}
                />
              ))}
          </article>
        ))}
        {candidates.data && !candidates.data.length && (
          <p className="rounded-xl border p-8 text-center text-muted-foreground">
            Cửa hàng này chưa có nhân viên đang làm.
          </p>
        )}
      </section>
      {owner && suggestions.data && (
        <div className="mt-6">
          <RaiseSettingsCard settings={suggestions.data.settings} />
        </div>
      )}
    </>
  );
}
