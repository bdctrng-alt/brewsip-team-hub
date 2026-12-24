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
  reviewAgain,
  SLOTS,
  STATUS,
  type Reason,
  type ReviewStatus,
  type Slot,
  type Task,
} from "@/lib/checklist";
import { localDate } from "@/lib/performance";
import { vnd } from "@/lib/revenue";
import { addDays } from "@/lib/schedule";

const SELECT = "h-11 w-full rounded-md border bg-background px-3";
const VIEWS: { key: string; label: string; has: (t: Task) => boolean }[] = [
  { key: "review", label: "Chờ xác nhận", has: (t) => t.review_status === "pending" },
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
        Việc còn tồn hoặc chờ xác nhận luôn hiện ở đây, kể cả khi đã quá khoảng ngày bạn chọn.
      </p>
      <div className="space-y-3">
        {shown.list.map((t) => (
          <BacklogCard key={t.id} t={t} canManage={q.data.can_manage} />
        ))}
        {!shown.list.length && (
          <p className="rounded-xl border p-6 text-center text-muted-foreground">
            {shown.key === "review"
              ? "Không có việc nào chờ bạn xác nhận."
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
                {missed.reported_by && (
                  <span className="block font-normal">Người ghi: {missed.reported_by}</span>
                )}
              </>
            ) : t.block_reason ? (
              <>
                {reasonText(t.block_reason)}
                {t.block_note ? ` (${t.block_note})` : ""}
                {t.blocked_name && (
                  <span className="block font-normal">Người ghi: {t.blocked_name}</span>
                )}
              </>
            ) : (
              "Không có. Nhân viên đã tick nhưng quản lý chấm không đạt."
            )}
          </Field>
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
            {t.reviewed_at && !waiting && (
              <span className="block font-normal">
                {t.review_note ? `Vì: ${t.review_note}. ` : ""}
                {t.reviewed_name}, {dmhm(t.reviewed_at)}
              </span>
            )}
            {reviewAgain(t) && (
              <span className="block font-normal">
                Cần xem lại vì có thay đổi sau lần kết luận trước
                {t.review_note ? ` (“${t.review_note}”)` : ""}.
              </span>
            )}
          </Field>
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
      {canManage && !waiting && t.review_status !== "none" && !again && (
        <Button variant="outline" className="min-h-11" onClick={() => setAgain(true)}>
          Sửa kết luận
        </Button>
      )}
      {canManage && (waiting || again) && (
        <ReviewForm t={t} pending={pending} error={error} act={act} />
      )}
    </article>
  );
}

function ReviewForm({
  t,
  pending,
  error,
  act,
}: {
  t: Task;
  pending: boolean;
  error: string;
  act: ReturnType<typeof useTaskAction>["act"];
}) {
  const missed = t.moves[0];
  // What staff wrote stays theirs; only a missing reason, or the manager's own, can be filled in here.
  const askReason = !!missed && (!missed.reason || missed.by_manager);
  const [reason, setReason] = useState<Reason | "">(
    missed?.by_manager ? (missed.reason ?? "") : "",
  );
  const [note, setNote] = useState("");
  const now: ReviewStatus = t.review_status;
  const needsNote = !note.trim();
  const review = (decision: "objective" | "subjective" | "done") =>
    act({
      task: t.id,
      action: "review",
      decision,
      note,
      ...(askReason && reason && decision !== "done" ? { reason } : {}),
    });
  // The reason on record; "chủ quan" against it is allowed, but must be explained.
  const said = (askReason ? reason : missed ? missed.reason : t.block_reason) || null;
  const other = reason === "other" && needsNote;
  return (
    <div className="space-y-2 rounded-lg border bg-card p-3">
      {askReason && (
        <label className="block space-y-1">
          <span className="font-medium">
            Nguyên nhân <span className="font-normal">(chưa có nhân viên nào ghi)</span>
          </span>
          <select
            className={SELECT}
            value={reason}
            onChange={(e) => setReason(e.target.value as Reason | "")}
          >
            <option value="">Chưa rõ nguyên nhân</option>
            {Object.entries(REASONS).map(([k, v]) => (
              <option key={k} value={k}>
                {v}
              </option>
            ))}
          </select>
        </label>
      )}
      <Textarea
        aria-label="Ghi chú xác nhận"
        placeholder={
          said || missed
            ? "Vì sao kết luận như vậy (bắt buộc khi chọn Chủ quan)"
            : "Ghi chú (bắt buộc)"
        }
        maxLength={1000}
        value={note}
        onChange={(e) => setNote(e.target.value)}
      />
      {said && now !== "subjective" && (
        <p className="text-xs text-muted-foreground">
          Lý do đang ghi là “{reasonText(said)}”. Nếu vẫn chọn Chủ quan, hãy ghi rõ vì sao, ví dụ:
          có thể báo sớm hơn, thiết bị vẫn dùng được.
        </p>
      )}
      <OperationError error={error} />
      <div className="grid gap-2 sm:grid-cols-3">
        {now !== "objective" && (
          <Button
            className="min-h-11"
            disabled={pending || other || (askReason ? !reason : !missed && !said && needsNote)}
            onClick={() => review("objective")}
          >
            Khách quan, không trừ
          </Button>
        )}
        {now !== "subjective" && (
          <Button
            className="min-h-11"
            variant="destructive"
            disabled={pending || needsNote}
            onClick={() => review("subjective")}
          >
            Chủ quan
          </Button>
        )}
        {isOpen(t) && (
          <Button
            className="min-h-11"
            variant="outline"
            disabled={pending}
            onClick={() => review("done")}
          >
            Đã làm, quên tick
          </Button>
        )}
      </div>
      {askReason && !reason && now !== "objective" && (
        <p className="text-xs text-muted-foreground">
          Chọn nguyên nhân thì mới xác nhận khách quan được.
        </p>
      )}
    </div>
  );
}
