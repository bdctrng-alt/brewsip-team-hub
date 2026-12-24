import { useState, type ReactNode } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { Link } from "@tanstack/react-router";
import { useAuth } from "./AuthProvider";
import { Moves, useTaskAction } from "./ChecklistDay";
import { LoadError } from "./LoadError";
import { OperationError } from "./OperationalUI";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { Textarea } from "./ui/textarea";
import { getChecklistBacklog } from "@/lib/checklist.functions";
import {
  age,
  cardTone,
  dm,
  dmhm,
  isDone,
  isOld,
  isOpen,
  isStuck,
  NO_REASON,
  REASONS,
  reasonText,
  REVIEW,
  needsBasisNote,
  needsReview,
  staffReason,
  SLOTS,
  STATUS,
  type Basis,
  type Decision,
  type Reason,
  type Slot,
  type Task,
} from "@/lib/checklist";
import { localDate } from "@/lib/performance";
import { vnd } from "@/lib/revenue";
import { addDays } from "@/lib/schedule";

const SELECT = "h-11 w-full rounded-md border bg-background px-3";
const VIEWS: { key: string; label: string; has: (t: Task) => boolean }[] = [
  { key: "review", label: "Cần kết luận", has: needsReview },
  { key: "noreason", label: NO_REASON, has: (t) => !!t.moves[0] && !t.moves[0].reason },
  { key: "open", label: "Còn tồn", has: isStuck },
  { key: "old", label: "Tồn quá 1 ngày", has: (t) => isOld(t) },
  { key: "all", label: "Tất cả", has: () => true },
];

/** Every task a shift did not finish: why, who had it first, who did it in the end. */
export function ChecklistBacklog({ store }: { store: string }) {
  const { access } = useAuth();
  const today = localDate();
  const [from, setFrom] = useState(addDays(today, -7));
  const [to, setTo] = useState(today);
  const [view, setView] = useState("");
  const [slot, setSlot] = useState<Slot | "">("");
  const fetch = useServerFn(getChecklistBacklog);
  const q = useQuery({
    queryKey: ["v1-checklist-backlog", access?.userId, store, from, to],
    queryFn: () => fetch({ data: { store, from, to } }),
    enabled: !!access && !!store && store !== "all" && !!from && !!to,
    retry: false,
  });
  if (q.isPending) return <p role="status">Đang tải…</p>;
  if (q.error) return <LoadError text={q.error.message} onRetry={() => void q.refetch()} />;
  const tasks = q.data.tasks.filter((t) => !slot || t.origin_slot === slot);
  const groups = VIEWS.map((v) => ({ ...v, list: tasks.filter(v.has) }));
  // Opens on what needs somebody; falls back to everything when nothing does.
  const shown =
    groups.find((g) => g.key === view) ??
    groups.find((g) => ["review", "old"].includes(g.key) && g.list.length > 0) ??
    groups.at(-1)!;
  return (
    <>
      <div className="mb-3 flex flex-wrap gap-2" role="group" aria-label="Lọc theo tình trạng">
        {groups.map((g) => (
          <Button
            key={g.key}
            size="sm"
            className="min-h-11"
            variant={shown.key === g.key ? "default" : "outline"}
            aria-pressed={shown.key === g.key}
            onClick={() => setView(g.key)}
          >
            {g.label} ({g.list.length})
          </Button>
        ))}
      </div>
      <div className="mb-2 grid max-w-2xl grid-cols-2 gap-3 sm:grid-cols-3">
        <label className="space-y-1 text-sm">
          <span>Từ ngày</span>
          <Input
            type="date"
            className="h-11"
            value={from}
            max={to}
            onChange={(e) => e.target.value && setFrom(e.target.value)}
          />
        </label>
        <label className="space-y-1 text-sm">
          <span>Đến ngày</span>
          <Input
            type="date"
            className="h-11"
            value={to}
            min={from}
            onChange={(e) => e.target.value && setTo(e.target.value)}
          />
        </label>
        <label className="col-span-2 space-y-1 text-sm sm:col-span-1">
          <span>Ca gốc</span>
          <select
            className={SELECT}
            value={slot}
            onChange={(e) => setSlot(e.target.value as Slot | "")}
          >
            <option value="">Tất cả các ca</option>
            {Object.entries(SLOTS).map(([k, v]) => (
              <option key={k} value={k}>
                {v}
              </option>
            ))}
          </select>
        </label>
      </div>
      <p className="mb-4 text-xs text-muted-foreground">
        Việc còn tồn hoặc cần kết luận luôn hiện ở đây, kể cả khi đã quá khoảng ngày bạn chọn.
      </p>
      <div className="space-y-3">
        {shown.list.map((t) => (
          <BacklogCard key={t.id} t={t} canManage={q.data.can_manage} />
        ))}
        {!shown.list.length && (
          <p className="rounded-xl border p-6 text-center text-muted-foreground">
            {shown.key === "review"
              ? "Không có việc nào chờ bạn kết luận."
              : "Không có việc nào ở mục này."}
          </p>
        )}
      </div>
    </>
  );
}

function Field({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div>
      <dt className="text-xs text-muted-foreground">{label}</dt>
      <dd className="font-medium">{children}</dd>
    </div>
  );
}

function BacklogCard({ t, canManage }: { t: Task; canManage: boolean }) {
  const [again, setAgain] = useState(false);
  const { act, pending, error } = useTaskAction(() => setAgain(false));
  const waiting = t.review_status === "pending";
  const missed = t.moves[0];
  // Before the first hand-over: later names belong to the shifts that took it over.
  const first =
    (missed ? (missed.assigned_to ?? missed.started_by) : t.assigned_name) ??
    `Cả ${SLOTS[t.origin_slot].toLowerCase()}`;
  const slotDay = (s: Slot, d: string) => `${SLOTS[s]} ${dm(d)}`;
  return (
    <article
      className={`space-y-3 rounded-xl border border-l-4 p-4 text-sm ${cardTone(t)}`}
      aria-label={t.label}
    >
      <p className="flex flex-wrap items-center gap-2">
        <b className="mr-auto text-base">{t.label}</b>
        <span className={`rounded-full px-2 py-0.5 text-xs font-medium ${STATUS[t.status].tone}`}>
          {isStuck(t)
            ? "Còn tồn"
            : isOpen(t) && missed
              ? "Không làm trong ca"
              : STATUS[t.status].label}
        </span>
      </p>
      {isOld(t) && (
        <p className="rounded-lg bg-red-600 p-2 font-medium text-white">
          Tồn quá 1 ngày. Hãy cho người làm, hoặc hủy nếu không cần nữa.
        </p>
      )}
      {isOpen(t) && !t.transferable && waiting && (
        <p className="rounded-lg bg-red-100 p-2 font-medium text-red-950">
          Việc này không được chuyển ca nên cần bạn xử lý.
        </p>
      )}
      <dl className="grid grid-cols-2 gap-x-3 gap-y-2">
        <Field label="Ca gốc">{slotDay(t.origin_slot, t.origin_date)}</Field>
        <Field label="Người phụ trách ban đầu">{first}</Field>
        {isDone(t) ? (
          <Field label="Người làm xong">
            {t.done_name ?? "Quản lý xác nhận"}
            <span className="block font-normal">
              {t.done_slot ? `${SLOTS[t.done_slot].toLowerCase()}, ` : ""}
              {dmhm(t.done_at!)}
            </span>
          </Field>
        ) : (
          <Field label="Ca đang nhận">
            {t.status === "cancelled"
              ? "Đã hủy"
              : t.transferable
                ? slotDay(t.holder_slot, t.holder_date)
                : "Không chuyển ca"}
          </Field>
        )}
        <Field label="Số lần chuyển ca">{t.moves.filter((m) => m.to_slot).length}</Field>
        {missed && (
          <Field label="Thời gian tồn">
            {t.status === "cancelled"
              ? "Đã hủy"
              : age(missed.at, isDone(t) ? Date.parse(t.done_at!) : Date.now())}
          </Field>
        )}
      </dl>
      <dl className="space-y-2">
        <div className="rounded-lg border bg-card p-3">
          <Field label={missed?.by_manager ? "Lý do (quản lý ghi)" : "Lý do nhân viên báo"}>
            {missed ? (
              <>
                {reasonText(missed.reason)}
                {missed.note ? ` (${missed.note})` : ""}
                <Who name={missed.reported_by} at={missed.reported_at} />
              </>
            ) : t.block_reason ? (
              <>
                {reasonText(t.block_reason)}
                {t.block_note ? ` (${t.block_note})` : ""}
                <Who name={t.blocked_name} at={t.blocked_at} />
              </>
            ) : (
              "Không có. Nhân viên đã tick nhưng quản lý chấm không đạt."
            )}
          </Field>
          {t.extra_reasons.map((x) => (
            <div key={x.at} className="mt-2 border-t pt-2">
              <Field label="Nhân viên bổ sung sau khi có kết luận">
                {reasonText(x.reason)}
                {x.note ? ` (${x.note})` : ""}
                <Who name={x.by} at={x.at} />
              </Field>
            </div>
          ))}
        </div>
        <div className="rounded-lg border bg-card p-3">
          <Field label="Quản lý kết luận trách nhiệm">
            {t.review_status === "none" ? (
              "Không cần"
            ) : (
              <span
                className={`inline-block rounded-full px-2 py-0.5 text-xs ${REVIEW[t.review_status].tone}`}
              >
                {REVIEW[t.review_status].label}
              </span>
            )}
            {t.reviewed_at ? (
              <>
                {t.review_basis === "agree" && (
                  <span className="block font-normal">Đồng ý với lý do nhân viên đã báo.</span>
                )}
                {t.review_note && (
                  <span className="block font-normal">
                    {t.review_status === "subjective" ? "Căn cứ" : "Ghi chú"}: {t.review_note}
                  </span>
                )}
                <Who name={t.reviewed_name} at={t.reviewed_at} />
              </>
            ) : (
              waiting && <span className="block font-normal">Chưa có ai kết luận.</span>
            )}
          </Field>
          {t.review_again && (
            <p className="mt-2 rounded-lg bg-amber-100 p-2 font-medium text-amber-950">
              {waiting
                ? "Việc được mở lại sau kết luận trước. Hãy kết luận lại."
                : "Có thay đổi sau kết luận này. Kết luận vẫn giữ nguyên cho đến khi quản lý xem lại."}
            </p>
          )}
          {t.decisions.length > 1 && <Earlier list={t.decisions.slice(0, -1)} />}
        </div>
      </dl>
      {missed && (
        <details>
          <summary className="flex min-h-11 cursor-pointer items-center text-primary underline">
            Xem lại từng ca ({t.moves.length})
          </summary>
          <Moves moves={t.moves} />
        </details>
      )}
      <p className="rounded-lg bg-muted/60 p-2 text-xs">
        Tham khảo ca đó: doanh thu{" "}
        {t.shift_revenue === null || t.shift_revenue === undefined
          ? "chưa nhập"
          : vnd(t.shift_revenue)}
        {t.shift_busy ? " · có báo khách đông" : ""}
        {t.shift_note ? ` · ghi chú: ${t.shift_note}` : ""}
      </p>
      {t.review_status === "subjective" && (
        <p>
          Muốn trừ điểm thì{" "}
          <Link to="/vi-pham" className="text-primary underline">
            lập biên bản vi phạm
          </Link>
          . Hệ thống không tự lập.
        </p>
      )}
      {canManage && t.reviewed_at && t.review_status !== "none" && !again && (
        <Button variant="outline" className="min-h-11" onClick={() => setAgain(true)}>
          Sửa kết luận
        </Button>
      )}
      {canManage && ((waiting && !t.reviewed_at) || again) && (
        <ReviewForm
          t={t}
          pending={pending}
          error={error}
          act={act}
          {...(again ? { onCancel: () => setAgain(false) } : {})}
        />
      )}
    </article>
  );
}

function Who({ name, at }: { name: string | null; at: string | null }) {
  if (!name) return null;
  return (
    <span className="block font-normal text-muted-foreground">
      {name}
      {at ? `, ${dmhm(at)}` : ""}
    </span>
  );
}

function Earlier({ list }: { list: Decision[] }) {
  return (
    <details>
      <summary className="flex min-h-11 cursor-pointer items-center text-primary underline">
        Các kết luận trước ({list.length})
      </summary>
      <ul className="space-y-2">
        {[...list].reverse().map((x) => (
          <li key={x.at} className="border-l-2 pl-3">
            <b>{REVIEW[x.decision].label}</b>
            {x.basis === "agree" ? ", đồng ý với lý do nhân viên đã báo" : ""}
            {x.note ? `. ${x.note}` : ""}
            <Who name={x.by} at={x.at} />
          </li>
        ))}
      </ul>
    </details>
  );
}

const CHOICES = ["objective", "subjective", "pending"] as const;
const HINT = {
  objective: "KPI không tính lỗi việc này.",
  subjective: "KPI tính là chưa làm.",
  pending: "Tạm thời không tính lỗi, kết luận sau.",
};

function Choice({
  name,
  checked,
  onPick,
  children,
}: {
  name: string;
  checked: boolean;
  onPick: () => void;
  children: ReactNode;
}) {
  return (
    <label
      className={`flex min-h-11 items-center gap-3 rounded-md border px-3 py-2 ${checked ? "border-primary bg-accent" : ""}`}
    >
      <input
        type="radio"
        name={name}
        className="size-5 shrink-0 accent-primary"
        checked={checked}
        onChange={onPick}
      />
      <span>{children}</span>
    </label>
  );
}

function ReviewForm({
  t,
  pending,
  error,
  act,
  onCancel,
}: {
  t: Task;
  pending: boolean;
  error: string;
  act: ReturnType<typeof useTaskAction>["act"];
  onCancel?: () => void;
}) {
  const [decision, setDecision] = useState<(typeof CHOICES)[number] | null>(null);
  const [basis, setBasis] = useState<Basis | null>(null);
  const [note, setNote] = useState("");
  // Only for the figures by cause, and only while no staff member wrote one: theirs is never replaced.
  const [cause, setCause] = useState<Reason | "">("");
  const said = staffReason(t);
  const fault = decision === "subjective";
  const mustWrite = !!decision && needsBasisNote(decision, basis, said);
  const askCause =
    !said && !!t.moves[0] && !t.moves[0].reason && !!decision && decision !== "pending";
  const ready = !!decision && (!fault || !said || !!basis) && (!mustWrite || !!note.trim());
  return (
    <div className="space-y-3 rounded-lg border bg-card p-3">
      <fieldset className="space-y-1">
        <legend className="mb-1 font-medium">Kết luận của quản lý</legend>
        {CHOICES.map((k) => (
          <Choice
            key={k}
            name={`decision-${t.id}`}
            checked={decision === k}
            onPick={() => setDecision(k)}
          >
            <b>{REVIEW[k].label}</b>
            <span className="block text-xs text-muted-foreground">{HINT[k]}</span>
          </Choice>
        ))}
      </fieldset>
      {fault && said && (
        <fieldset className="space-y-1">
          <legend className="mb-1 font-medium">Căn cứ</legend>
          <Choice
            name={`basis-${t.id}`}
            checked={basis === "agree"}
            onPick={() => setBasis("agree")}
          >
            Đồng ý với lý do nhân viên đã báo
          </Choice>
          <Choice
            name={`basis-${t.id}`}
            checked={basis === "other"}
            onPick={() => setBasis("other")}
          >
            Kết luận có căn cứ khác
          </Choice>
        </fieldset>
      )}
      {fault && !said && <p>Nhân viên chưa báo lý do nên cần ghi căn cứ.</p>}
      {mustWrite && (
        <Textarea
          aria-label="Lý do kết luận của quản lý"
          placeholder="Lý do kết luận của quản lý (bắt buộc)"
          maxLength={1000}
          value={note}
          onChange={(e) => setNote(e.target.value)}
        />
      )}
      {askCause && (
        <label className="block space-y-1">
          <span>Nguyên nhân để thống kê (không bắt buộc)</span>
          <select
            className={SELECT}
            value={cause}
            onChange={(e) => setCause(e.target.value as Reason | "")}
          >
            <option value="">{NO_REASON}</option>
            {Object.entries(REASONS)
              .filter(([k]) => k !== "other")
              .map(([k, v]) => (
                <option key={k} value={k}>
                  {v}
                </option>
              ))}
          </select>
        </label>
      )}
      <OperationError error={error} />
      <div className="flex gap-2">
        <Button
          className="min-h-11 flex-1"
          disabled={pending || !ready}
          onClick={() =>
            decision &&
            act({
              task: t.id,
              action: "review",
              decision,
              ...(fault && said && basis ? { basis } : {}),
              ...(mustWrite ? { note } : {}),
              ...(askCause && cause ? { reason: cause } : {}),
            })
          }
        >
          {pending ? "Đang lưu…" : "Lưu kết luận"}
        </Button>
        {onCancel && (
          <Button className="min-h-11" variant="outline" onClick={onCancel}>
            Đóng
          </Button>
        )}
      </div>
      {isOpen(t) && (
        <Button
          className="min-h-11 w-full"
          variant="ghost"
          disabled={pending}
          onClick={() => act({ task: t.id, action: "review", decision: "done" })}
        >
          Thực ra đã làm, chỉ quên tick
        </Button>
      )}
    </div>
  );
}
