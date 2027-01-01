import { useState, type ReactNode } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { Link } from "@tanstack/react-router";
import { useAuth } from "./AuthProvider";
import { ConfirmButton } from "./ConfirmButton";
import { Moves, useManyAction, useTaskAction } from "./ChecklistDay";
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
  fits,
  isDone,
  isOld,
  isOpen,
  isStuck,
  NO_REASON,
  reasonText,
  REVIEW,
  needsReview,
  SLOTS,
  STATUS,
  type Backlog,
  type Decision,
  type ManyInput,
  type Slot,
  type Task,
  reportPoints,
  taskCost,
} from "@/lib/checklist";
import { weightLabel } from "@/lib/bonus-sheet";
import { localDate } from "@/lib/performance";
import { addDays } from "@/lib/schedule";
import { isJumping } from "@/lib/jump";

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
  // "tồn quá 1 ngày" on Tổng quan opens that group; "chờ kết luận" is the default one.
  const [view, setView] = useState(() => (isJumping("checklist_stuck") ? "old" : ""));
  const [slot, setSlot] = useState<Slot | "">("");
  const [picking, setPicking] = useState(false);
  const [said, setSaid] = useState("");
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
      {q.data.can_manage && (shown.list.length > 1 || picking || said) && (
        <div className="mb-4 space-y-2">
          {said && (
            <p role="status" className="rounded-lg bg-green-100 p-3 text-sm text-green-950">
              {said}
            </p>
          )}
          {!picking && shown.list.length > 1 && (
            <Button
              className="min-h-11 w-full sm:w-auto"
              variant="outline"
              onClick={() => {
                setSaid("");
                setPicking(true);
              }}
            >
              Xử lý nhiều việc một lượt
            </Button>
          )}
        </div>
      )}
      {picking && (
        <PickMany
          key={shown.key + slot}
          tasks={shown.list}
          onClose={(text) => {
            setPicking(false);
            setSaid(text ?? "");
          }}
        />
      )}
      <div className={picking ? "hidden" : "space-y-3"}>
        {shown.list.map((t, i) => (
          <BacklogCard key={t.id} t={t} b={q.data} first={i === 0} />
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

const MANY: { action: ManyInput["action"]; label: string; said: string; ask: string }[] = [
  {
    action: "done",
    label: "Đã làm, chỉ quên tick",
    said: "ghi là đã làm",
    ask: "Các việc này được ghi là đã làm đúng ca. Không ai bị trừ điểm.",
  },
  {
    action: "objective",
    label: "Không tính lỗi",
    said: "không tính lỗi",
    ask: "Không ai bị trừ điểm. Việc chưa làm vẫn còn trong danh sách để làm tiếp.",
  },
  {
    action: "cancel",
    label: "Hủy, không cần làm nữa",
    said: "hủy",
    ask: "Việc hết tồn, không phải kết luận nữa, không ai bị trừ điểm. Hủy rồi không mở lại được.",
  },
];
/** Short rows to tick, by shift, and one decision for all of them. */
function PickMany({ tasks, onClose }: { tasks: Task[]; onClose: (said?: string) => void }) {
  const [ids, setIds] = useState<string[]>([]);
  const [did, setDid] = useState("");
  const m = useManyAction((r) =>
    onClose(
      `Đã ${did} ${r.done} việc.${r.left ? ` Còn ${r.left} việc chưa xử lý được: ${r.why}` : ""}`,
    ),
  );
  const picked = tasks.filter((t) => ids.includes(t.id));
  const groups = new Map<string, Task[]>();
  for (const t of tasks) {
    const k = `${SLOTS[t.origin_slot]} ${dm(t.origin_date)}`;
    groups.set(k, [...(groups.get(k) ?? []), t]);
  }
  const toggle = (list: Task[], on: boolean) => {
    const of = list.map((t) => t.id);
    setIds((x) => [...x.filter((i) => !of.includes(i)), ...(on ? of : [])]);
  };
  return (
    <section className="mb-5 space-y-3" aria-label="Xử lý nhiều việc một lượt">
      {[...groups].map(([name, list]) => (
        <fieldset key={name} className="rounded-xl border bg-card p-3 text-sm">
          <legend className="sr-only">{name}</legend>
          <label className="flex min-h-11 items-center gap-3 border-b font-semibold">
            <input
              type="checkbox"
              className="size-6 shrink-0 accent-primary"
              checked={list.every((t) => ids.includes(t.id))}
              onChange={(e) => toggle(list, e.target.checked)}
            />
            {name}: cả {list.length} việc
          </label>
          {list.map((t) => (
            <label key={t.id} className="flex min-h-11 items-center gap-3 py-1">
              <input
                type="checkbox"
                className="size-6 shrink-0 accent-primary"
                checked={ids.includes(t.id)}
                onChange={(e) => toggle([t], e.target.checked)}
              />
              <span>
                {t.label}
                {isDone(t) && <span className="block text-xs text-green-700">Đã làm xong</span>}
              </span>
            </label>
          ))}
        </fieldset>
      ))}
      <div className="sticky bottom-20 z-10 space-y-1 rounded-xl border bg-card px-3 py-2 shadow-lg md:bottom-2">
        <OperationError error={m.error ? m.error.message : ""} />
        <div className="flex items-center justify-between gap-2">
          <p className="text-sm font-medium">
            {picked.length ? `Đã chọn ${picked.length} việc` : "Tick những việc cần xử lý"}
          </p>
          <Button variant="ghost" className="min-h-11" onClick={() => onClose()}>
            Đóng
          </Button>
        </div>
        {/* Side by side and only once something is ticked: on a phone this must not cover the list. */}
        <div
          className={
            picked.length
              ? "grid grid-cols-3 gap-2 [&>button]:h-auto [&>button]:min-h-14 [&>button]:whitespace-normal [&>button]:px-2 [&>button]:text-xs sm:[&>button]:text-sm"
              : "hidden"
          }
        >
          {MANY.map((x) => {
            const list = picked.filter((t) => fits(t, x.action)).slice(0, 100);
            return (
              <ConfirmButton
                key={x.action}
                label={`${x.label} (${list.length})`}
                title={`${x.label}: ${list.length} việc?`}
                variant={x.action === "objective" ? "default" : "outline"}
                disabled={m.isPending || !list.length}
                onConfirm={() => {
                  setDid(x.said);
                  m.mutate({ tasks: list.map((t) => t.id), action: x.action });
                }}
              >
                <p>{x.ask}</p>
                {list.length < picked.length && (
                  <p>{picked.length - list.length} việc còn lại đã chọn không hợp với cách này.</p>
                )}
              </ConfirmButton>
            );
          })}
        </div>
      </div>
    </section>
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

function BacklogCard({ t, b, first }: { t: Task; b: Backlog; first: boolean }) {
  const [again, setAgain] = useState(false);
  const { act, pending, error } = useTaskAction(() => setAgain(false));
  const waiting = t.review_status === "pending";
  const missed = t.moves[0];
  const earlier = waiting ? t.decisions : t.decisions.slice(0, -1);
  // Before the first hand-over: later names belong to the shifts that took it over.
  const firstName =
    (missed ? (missed.assigned_to ?? missed.started_by) : t.assigned_name) ??
    `Cả ${SLOTS[t.origin_slot].toLowerCase()}`;
  const slotDay = (s: Slot, d: string) => `${SLOTS[s]} ${dm(d)}`;
  return (
    <article
      data-jump={first ? "checklist_review checklist_stuck" : undefined}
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
          Tồn quá 1 ngày. Nhờ ca hiện tại làm nốt
          {b.can_manage ? ", hoặc bấm “Hủy việc này” ở dưới nếu không cần nữa" : ""}.
        </p>
      )}
      {isOpen(t) && !t.transferable && waiting && (
        <p className="rounded-lg bg-red-100 p-2 font-medium text-red-950">
          Việc này không được chuyển ca nên cần bạn xử lý.
        </p>
      )}
      <dl className="grid grid-cols-2 gap-x-3 gap-y-2">
        <Field label="Ca gốc">{slotDay(t.origin_slot, t.origin_date)}</Field>
        <Field label="Người phụ trách ban đầu">{firstName}</Field>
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
          {t.extra_reasons
            .filter((x) => x.seq === 1)
            .map((x) => (
              <div key={x.at} className="mt-2 border-t pt-2">
                <Field label="Nhân viên bổ sung thêm">
                  {reasonText(x.reason)}
                  {x.note ? ` (${x.note})` : ""}
                  <Who name={x.by} at={x.at} />
                </Field>
              </div>
            ))}
        </div>
        <div className="rounded-lg border bg-card p-3">
          <Field label="Kết luận của quản lý">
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
              <>
                {t.review_note && <span className="block font-normal">{t.review_note}</span>}
                <Who name={t.reviewed_name} at={t.reviewed_at} />
              </>
            )}
          </Field>
          {t.review_again && (
            <p className="mt-2 rounded-lg bg-amber-100 p-2 font-medium text-amber-950">
              {waiting
                ? "Việc được mở lại sau kết luận trước. Hãy kết luận lại."
                : "Nhân viên bổ sung lý do sau kết luận này. Hãy xem lại."}
            </p>
          )}
          {(t.reports ?? []).map((r, i) => (
            <p key={i} className="mt-2">
              Biên bản: <b>{r.name}</b>,{" "}
              {r.status === "rejected" ? "đã hủy, không trừ điểm" : `trừ ${r.points} điểm`}
            </p>
          ))}
          {b.can_manage &&
            t.review_status !== "none" &&
            (waiting || t.review_again || again ? (
              <ReviewForm
                t={t}
                b={b}
                pending={pending}
                error={error}
                act={act}
                {...(again ? { onCancel: () => setAgain(false) } : {})}
              />
            ) : (
              <Button
                variant="outline"
                size="sm"
                className="mt-2 min-h-11"
                onClick={() => setAgain(true)}
              >
                Sửa kết luận
              </Button>
            ))}
          {t.review_status === "subjective" && !t.reports?.some((r) => r.status !== "rejected") && (
            <p className="mt-2 text-xs">
              {b.report_rules?.undone ? (
                "Muốn trừ điểm một bạn thì bấm Sửa kết luận, Tính lỗi, rồi chọn Lập biên bản luôn."
              ) : (
                <>
                  Muốn trừ điểm thì{" "}
                  <Link to="/vi-pham" className="text-primary underline">
                    lập biên bản vi phạm
                  </Link>
                  . Hệ thống không tự lập.
                </>
              )}
            </p>
          )}
          {earlier.length > 0 && <Earlier list={earlier} />}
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
      {b.can_manage && isOpen(t) && (
        <>
          {!waiting && !t.review_again && !again && <OperationError error={error} />}
          <ConfirmButton
            label="Hủy việc này"
            title={`Hủy “${t.label}”?`}
            variant="outline"
            disabled={pending}
            onConfirm={() => act({ task: t.id, action: "cancel" })}
          >
            <p>
              {t.review_status === "subjective"
                ? "Việc hết tồn. Lỗi đã tính vẫn giữ nguyên."
                : "Việc hết tồn, không phải kết luận nữa, không ai bị trừ điểm."}{" "}
              Hủy rồi không mở lại được.
            </p>
          </ConfirmButton>
        </>
      )}
      {(t.shift_busy || t.shift_note) && (
        <p className="rounded-lg bg-muted/60 p-2 text-xs">
          Tham khảo ca đó:{" "}
          {[t.shift_busy && "có báo khách đông", t.shift_note && `ghi chú: ${t.shift_note}`]
            .filter(Boolean)
            .join(" · ")}
        </p>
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
            {x.note ? `. ${x.note}` : ""}
            <Who name={x.by} at={x.at} />
          </li>
        ))}
      </ul>
    </details>
  );
}

/** Owner 2026-12-24: the reason sounds right = one tap. It does not = write why, and it counts as a fault. */
function ReviewForm({
  t,
  b,
  pending,
  error,
  act,
  onCancel,
}: {
  t: Task;
  b: Backlog;
  pending: boolean;
  error: string;
  act: ReturnType<typeof useTaskAction>["act"];
  onCancel?: () => void;
}) {
  const [fault, setFault] = useState(false);
  const [note, setNote] = useState("");
  const [report, setReport] = useState(false);
  const [who, setWho] = useState("");
  const points = reportPoints(t, "undone", b.report_rules);
  const cost = taskCost(t, b.report_rules);
  const people = b.people ?? [];
  const there = people.filter((p) => t.crew?.includes(p.id));
  const others = people.filter((p) => !t.crew?.includes(p.id));
  const standing = t.reports?.some((r) => r.status !== "rejected");
  const review = (decision: "objective" | "subjective" | "done") =>
    act({
      task: t.id,
      action: "review",
      decision,
      ...(decision === "subjective" ? { note, ...(report ? { report_employee: who } : {}) } : {}),
    });
  return (
    <div className="mt-2 space-y-2">
      <OperationError error={error} />
      {fault ? (
        <>
          <Textarea
            autoFocus
            aria-label="Vì sao tính lỗi"
            placeholder="Vì sao tính lỗi? (bắt buộc)"
            maxLength={1000}
            value={note}
            onChange={(e) => setNote(e.target.value)}
          />
          {!!points && people.length > 0 && (
            <div className="space-y-2 rounded-lg border p-3">
              <label className="flex min-h-11 items-center gap-3">
                <input
                  type="checkbox"
                  className="size-6 shrink-0 accent-primary"
                  checked={report}
                  onChange={(e) => setReport(e.target.checked)}
                />
                Lập biên bản luôn, trừ {points} điểm
              </label>
              {report && (
                <>
                  <select
                    aria-label="Trừ điểm bạn nào"
                    className="h-11 w-full rounded-md border bg-background px-3"
                    value={who}
                    onChange={(e) => setWho(e.target.value)}
                  >
                    <option value="">Chọn bạn bị trừ điểm</option>
                    {there.length > 0 && (
                      <optgroup label="Làm ca đó">
                        {there.map((p) => (
                          <option key={p.id} value={p.id}>
                            {p.name}
                          </option>
                        ))}
                      </optgroup>
                    )}
                    <optgroup label={there.length ? "Người khác" : "Nhân viên"}>
                      {others.map((p) => (
                        <option key={p.id} value={p.id}>
                          {p.name}
                        </option>
                      ))}
                    </optgroup>
                  </select>
                  <p className="text-xs text-muted-foreground">
                    Chỉ bạn này bị trừ điểm. Các bạn khác trong ca không bị trừ vì việc này.
                  </p>
                </>
              )}
            </div>
          )}
          {!!cost && !report && (
            <p className="text-xs text-muted-foreground">
              Việc {weightLabel[t.weight ?? 2]?.toLowerCase()}: mỗi bạn phụ trách việc này ở ca đó
              bị trừ {cost} điểm.
            </p>
          )}
          <div className="flex gap-2">
            <Button
              className="min-h-11 flex-1"
              variant="destructive"
              disabled={pending || !note.trim() || (report && !who)}
              onClick={() => review("subjective")}
            >
              {pending ? "Đang lưu…" : report ? "Lưu và lập biên bản" : "Lưu, tính lỗi"}
            </Button>
            <Button className="min-h-11" variant="outline" onClick={() => setFault(false)}>
              Quay lại
            </Button>
          </div>
        </>
      ) : (
        <>
          <div className="grid grid-cols-2 gap-2">
            {(t.review_status !== "objective" || t.review_again) && (
              <Button className="min-h-11" disabled={pending} onClick={() => review("objective")}>
                Không tính lỗi
              </Button>
            )}
            <Button
              className="min-h-11"
              variant="outline"
              disabled={pending}
              onClick={() => setFault(true)}
            >
              Tính lỗi
            </Button>
          </div>
          {standing && (
            <p className="text-xs">
              Chọn “Không tính lỗi” thì biên bản được hủy, điểm được trả lại.
            </p>
          )}
          <div className="flex flex-wrap gap-x-4">
            {isOpen(t) && (
              <Button
                variant="link"
                className="min-h-11 px-0"
                disabled={pending}
                onClick={() => review("done")}
              >
                Đã làm, chỉ quên tick
              </Button>
            )}
            {onCancel && (
              <Button variant="link" className="min-h-11 px-0" onClick={onCancel}>
                Đóng
              </Button>
            )}
          </div>
        </>
      )}
    </div>
  );
}
