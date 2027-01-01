import { useEffect, useState, type ReactNode } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { toast } from "sonner";
import { Camera, Check, ChevronDown, Clock, Snowflake } from "lucide-react";
import { useAuth } from "./AuthProvider";
import { Help } from "./Help";
import { LoadError } from "./LoadError";
import { FileUpload, OperationError, PrivateFile } from "./OperationalUI";
import { Button } from "./ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";
import { Textarea } from "./ui/textarea";
import { actOnMany, actOnTask, getChecklistDay, getTaskHistory } from "@/lib/checklist.functions";
import {
  type ManyInput,
  type ManyResult,
  nobodyIn,
  age,
  canUndo,
  cardTone,
  dayTotals,
  dm,
  dmhm,
  EVENT,
  hm,
  isDone,
  isLate,
  isLive,
  isLocked,
  isOld,
  isOpen,
  PRIORITY,
  REASONS,
  reasonText,
  REVIEW,
  SLOTS,
  sortTasks,
  staffLists,
  STATUS,
  unexplained,
  addReasonTo,
  type ActInput,
  type ChecklistDay as Day,
  type Move,
  type Slot,
  type SlotInfo,
  type Task,
  reportPoints,
  taskCost,
} from "@/lib/checklist";

const SELECT = "h-11 w-full rounded-md border bg-background px-3";
const CHIP = "rounded-full px-2 py-0.5 text-xs font-medium";

export function useChecklistDay(store: string, date?: string) {
  const { access } = useAuth();
  const fetch = useServerFn(getChecklistDay);
  return useQuery({
    queryKey: ["v1-checklist-day", access?.userId, store, date ?? "today"],
    queryFn: () => fetch({ data: { store, ...(date ? { date } : {}) } }),
    enabled: !!access && !!store && store !== "all",
    retry: false,
    // Colleagues tick the same list, and the shift changes while the page is open.
    refetchInterval: 60_000,
    refetchOnWindowFocus: true,
  });
}

const CHANGED = [
  "v1-checklist-day",
  "v1-checklist-backlog",
  "v1-checklist-history",
  "v1-checklist-report",
  "v1-inbox",
  "v1-shift",
  "v1-progress",
  "v1-violations",
];
/** One decision for many tasks at once. */
export function useManyAction(onDone: (r: ManyResult) => void) {
  const client = useQueryClient();
  const run = useServerFn(actOnMany);
  return useMutation({
    meta: { quiet: true },
    mutationFn: (data: ManyInput) => run({ data }),
    onSuccess: onDone,
    onSettled: () => Promise.all(CHANGED.map((k) => client.invalidateQueries({ queryKey: [k] }))),
  });
}

/** One write for every step on a task; the text of a refused step is shown where the person tapped. */
export function useTaskAction(onDone?: (t: Task) => void) {
  const client = useQueryClient();
  const run = useServerFn(actOnTask);
  const [error, setError] = useState("");
  const m = useMutation({
    meta: { quiet: true },
    mutationFn: (data: ActInput) => run({ data }),
    onSuccess: (t) => {
      setError("");
      onDone?.(t);
    },
    onError: (e) => setError(e instanceof Error ? e.message : "Không lưu được."),
    onSettled: () => Promise.all(CHANGED.map((k) => client.invalidateQueries({ queryKey: [k] }))),
  });
  return { act: m.mutate, pending: m.isPending, error };
}

/** "Hôm nay": the staff lists, with the figures of the day on top for Quản lý and above. */
export function ChecklistDay({ store, date }: { store: string; date?: string }) {
  const q = useChecklistDay(store, date);
  // A task opens by itself at its hour, also when nothing else on the list has changed.
  const [, tick] = useState(0);
  useEffect(() => {
    const id = setInterval(() => tick((n) => n + 1), 30_000);
    return () => clearInterval(id);
  }, []);
  if (q.isPending) return <p role="status">Đang tải checklist…</p>;
  if (q.error) return <LoadError text={q.error.message} onRetry={() => void q.refetch()} />;
  const d = q.data;
  const past = d.date !== d.today;
  return (
    <>
      {d.must_punch && !d.on_shift && !past && (
        <p
          role="alert"
          className="mb-4 rounded-lg border border-amber-300 bg-amber-50 p-3 text-sm text-amber-950"
        >
          Bạn chưa Vào ca nên chưa tick checklist được. Hãy quét mã QR ở quầy và bấm{" "}
          <strong>Vào ca</strong> trước.
        </p>
      )}
      {!d.has_templates && d.tasks.length === 0 && (
        <p className="mb-4 rounded-xl border p-6 text-center text-muted-foreground">
          {d.can_manage
            ? "Cửa hàng chưa có mẫu checklist. Mở tab “Mẫu checklist” và thêm mẫu cho Ca sáng, Ca chiều, Ca tối."
            : "Cửa hàng chưa có checklist. Nhờ Quản lý thêm mẫu."}
        </p>
      )}
      {nobodyIn(d) && !d.tasks.some((t) => t.origin_date === d.date) && (
        <p className="mb-4 rounded-xl border bg-card p-4 text-sm">
          <b className="block text-base">
            {past ? "Ngày này" : "Hôm nay"} không có ai trong lịch làm
          </b>
          {past
            ? "Checklist không mở, không ai bị tính lỗi."
            : "Checklist không mở, không ai bị tính lỗi. Có người quét mã Vào ca thì checklist tự mở."}
          {!past && d.can_report && " Nếu quán vẫn mở, hãy xếp và công bố lịch trong Lịch làm."}
        </p>
      )}
      {d.can_report ? <ManagerDay d={d} /> : past ? <BySlot d={d} /> : <StaffDay d={d} />}
    </>
  );
}

/** Two questions in this order: what must my shift do, and what can I do early for the shifts after it. */
function StaffDay({ d }: { d: Day }) {
  const l = staffLists(d);
  const todo = l.own.filter(isOpen);
  const done = [
    { title: "Việc của ca mình", list: l.own.filter(isDone) },
    { title: "Bạn làm trước cho ca sau", list: l.early },
    { title: "Bạn xử lý việc ca trước để lại", list: l.rescued },
  ].filter((g) => g.list.length > 0);
  const doneCount = done.reduce((n, g) => n + g.list.length, 0);
  const must = todo.length + l.backlog.length;
  const names = l.slots.map((s) => SLOTS[s].toLowerCase()).join(" + ");
  const hours = d.slots.filter((s) => l.slots.includes(s.slot));
  const ownDone = l.own.filter(isDone).length;
  const later = d.slots
    .map((s) => ({ s, list: l.ahead.filter((t) => t.origin_slot === s.slot) }))
    .filter((x) => x.list.length > 0);
  return (
    <>
      <section className="mb-5 rounded-xl border bg-card p-3" aria-label="Tóm tắt ca của bạn">
        <p className="flex items-baseline justify-between gap-2">
          <b className="text-lg">{names.charAt(0).toUpperCase() + names.slice(1)}</b>
          {hours.length > 0 && (
            <span className="text-sm text-muted-foreground">
              {hours[0]!.start}–{hours.at(-1)!.end}
            </span>
          )}
        </p>
        {l.own.length > 0 && (
          <>
            <div
              className="my-2 h-2 overflow-hidden rounded-full bg-muted"
              role="img"
              aria-label={`Xong ${ownDone} trong ${l.own.length} việc`}
            >
              <div
                className="h-full bg-green-600"
                style={{ width: `${(ownDone / l.own.length) * 100}%` }}
              />
            </div>
            <p className="text-sm">
              Đã xong {ownDone}/{l.own.length} việc của ca
            </p>
          </>
        )}
        <div className="mt-3 grid grid-cols-2 gap-2">
          <a href="#phai-lam" className="rounded-lg bg-primary p-3 text-primary-foreground">
            <span className="block text-2xl font-bold tabular-nums">{must}</span>
            <span className="text-sm">việc phải làm</span>
          </a>
          <a href="#lam-truoc" className="rounded-lg bg-teal-100 p-3 text-teal-950">
            <span className="block text-2xl font-bold tabular-nums">{l.ahead.length}</span>
            <span className="text-sm">việc ca sau, làm trước được</span>
          </a>
        </div>
      </section>
      <Section
        id="phai-lam"
        title={`Việc ${names} phải làm`}
        note={
          todo.length
            ? "Bấm ô vuông khi làm xong. Không làm được thì bấm “Chưa làm được” và chọn lý do."
            : l.own.length
              ? "Đã xong hết việc của ca. Cảm ơn bạn!"
              : "Ca này không có việc nào."
        }
        tone="border-primary/40"
      >
        {todo.map((t) => (
          <TaskCard key={t.id} t={t} d={d} />
        ))}
      </Section>
      {l.backlog.length > 0 && (
        <Section
          title={`Ca trước để lại, cần làm tiếp (${l.backlog.length})`}
          note="Làm xong thì bấm ô vuông. Lỗi không tính sang ca bạn."
          tone="border-amber-400 bg-amber-50/60"
        >
          <ShortList tasks={l.backlog} d={d} />
        </Section>
      )}
      <Section
        id="lam-truoc"
        title="Việc ca sau, bạn làm trước được"
        note={
          later.length
            ? "Xong việc ca mình thì làm tiếp các việc này. Ca sau không phải làm lại."
            : "Hiện không có việc nào của ca sau cần làm trước."
        }
        tone="border-teal-300 bg-teal-50/50"
      >
        {later.map(({ s, list }) => (
          <div key={s.slot} className="space-y-2">
            <h3 className="pt-1 text-sm font-semibold text-teal-900">
              Của {SLOTS[s.slot].toLowerCase()} ({s.start}–{s.end})
            </h3>
            {list.map((t) => (
              <TaskCard key={t.id} t={t} d={d} ahead />
            ))}
          </div>
        ))}
      </Section>
      {doneCount > 0 && (
        <details className="mb-5 rounded-xl border border-green-300 p-3">
          <summary className="flex min-h-11 cursor-pointer items-center justify-between gap-2 font-semibold">
            Đã xong hôm nay ({doneCount})
            <ChevronDown className="size-5 shrink-0" aria-hidden />
          </summary>
          {done.map((g) => (
            <div key={g.title} className="mt-2 space-y-2">
              <h3 className="pt-1 text-sm font-semibold">
                {g.title} ({g.list.length})
              </h3>
              {g.list.map((t) => (
                <TaskCard key={t.id} t={t} d={d} />
              ))}
            </div>
          ))}
        </details>
      )}
    </>
  );
}

/** Work left by earlier shifts must be seen, but not push the shift's own list off the screen. */
function ShortList({ tasks, d }: { tasks: Task[]; d: Day }) {
  const [all, setAll] = useState(false);
  const shown = all ? tasks : tasks.slice(0, 2);
  return (
    <>
      {shown.map((t) => (
        <TaskCard key={t.id} t={t} d={d} />
      ))}
      {tasks.length > 2 && (
        <Button variant="outline" className="min-h-11 w-full" onClick={() => setAll(!all)}>
          {all ? "Thu gọn" : `Xem thêm ${tasks.length - 2} việc`}
        </Button>
      )}
    </>
  );
}

function Tile({ label, value, tone = "" }: { label: string; value: ReactNode; tone?: string }) {
  return (
    <div className="flex flex-col justify-between gap-1 rounded-xl border bg-card p-3">
      <p className="text-[13px] leading-tight text-muted-foreground">{label}</p>
      <p className={`text-2xl font-bold tabular-nums ${tone}`}>{value}</p>
    </div>
  );
}

function ManagerDay({ d }: { d: Day }) {
  const n = dayTotals(d);
  const backlog = sortTasks(d.tasks.filter((t) => isOpen(t) && t.origin_date < d.date));
  return (
    <>
      <section
        className="mb-4 grid grid-cols-3 gap-2 lg:grid-cols-6"
        aria-label="Tổng quan checklist"
      >
        <Tile label="Tổng số việc" value={n.total} />
        <Tile label="Đã xong" value={n.done} tone="text-green-700" />
        <Tile label="Chưa xong" value={n.open} />
        <Tile label="Đang tồn đọng" value={n.backlog} tone={n.backlog ? "text-amber-700" : ""} />
        <Tile label="Ca khác làm trước" value={n.early} tone="text-teal-700" />
        <Tile label="Chờ kết luận" value={n.review} tone={n.review ? "text-violet-700" : ""} />
      </section>
      <BySlot d={d} />
      {backlog.length > 0 && (
        <Section
          title={`Việc tồn từ hôm trước (${backlog.length})`}
          tone="border-amber-400 bg-amber-50/60"
        >
          <ShortList tasks={backlog} d={d} />
        </Section>
      )}
    </>
  );
}
const ofSlot = (t: Task, date: string, slot: Slot) =>
  t.origin_date === date && t.origin_slot === slot;

/** One line per shift; the shift of this hour opens by itself, the others on a tap. */
function BySlot({ d }: { d: Day }) {
  const shifts = d.slots
    .map((s) => ({ s, list: sortTasks(d.tasks.filter((t) => ofSlot(t, d.date, s.slot))) }))
    .filter((x) => x.list.length > 0);
  return (
    <>
      <div className="mb-5 space-y-2">
        {shifts.map(({ s, list }) => (
          <SlotFold key={s.slot} s={s} list={list} d={d} />
        ))}
        {d.can_report && shifts.length > 0 && (
          <Help title="Số người trong ca dùng để làm gì?">
            <p>Chỉ để tham khảo khi xem lý do chưa xong, không tự miễn trách nhiệm.</p>
          </Help>
        )}
      </div>
      {d.has_templates && !d.tasks.length && !nobodyIn(d) && (
        <p className="rounded-xl border p-6 text-center text-muted-foreground">
          Ngày này không có việc nào.
        </p>
      )}
    </>
  );
}

function SlotFold({ s, list, d }: { s: SlotInfo; list: Task[]; d: Day }) {
  // Kept from the first look, so the list does not close by itself when the next shift starts.
  const [open, setOpen] = useState(d.date === d.today && d.now_slot === s.slot);
  const all = list.filter((t) => t.status !== "cancelled");
  const done = all.filter(isDone).length;
  return (
    <section className="rounded-xl border bg-card" aria-label={`Checklist ${SLOTS[s.slot]}`}>
      <button
        type="button"
        aria-expanded={open}
        className="block w-full p-3 text-left"
        onClick={() => setOpen(!open)}
      >
        <span className="flex items-baseline gap-2">
          <span className="font-semibold">{SLOTS[s.slot]}</span>
          <span className="flex-1 text-sm text-muted-foreground">
            {s.start}–{s.end}
          </span>
          <span className="text-sm font-medium">
            Xong {done}/{all.length} việc
          </span>
          <ChevronDown
            aria-hidden
            className={`size-4 self-center text-muted-foreground transition-transform ${open ? "rotate-180" : ""}`}
          />
        </span>
        <span className="my-2 block h-2 overflow-hidden rounded-full bg-muted">
          <span
            className="block h-full bg-green-600"
            style={{ width: `${all.length ? (done / all.length) * 100 : 0}%` }}
          />
        </span>
        {d.can_report && (
          <span className="block text-sm text-muted-foreground">
            {s.present} người đã chấm công
            {s.scheduled ? ` / ${s.scheduled} người trong lịch` : ""}
          </span>
        )}
        {s.busy && (
          <span className="block text-sm font-medium text-amber-800">Ca đã báo khách đông</span>
        )}
      </button>
      {open && (
        <div className="space-y-2 px-3 pb-3">
          {list.map((t) => (
            <TaskCard key={t.id} t={t} d={d} inShift />
          ))}
        </div>
      )}
    </section>
  );
}

function Section({
  id,
  title,
  note,
  tone = "",
  children,
}: {
  id?: string;
  title: string;
  note?: string;
  tone?: string;
  children: ReactNode;
}) {
  return (
    <section
      id={id}
      className={`mb-5 scroll-mt-24 rounded-xl border p-3 ${tone}`}
      aria-label={title}
    >
      <h2 className="font-semibold">{title}</h2>
      {note && <p className="text-sm text-muted-foreground">{note}</p>}
      <div className="mt-3 space-y-2">{children}</div>
    </section>
  );
}

type Panel = "done" | "block" | "explain" | "detail" | null;

/** ahead: listed under its own shift as optional work, so no shift label and nothing to report. */
export function TaskCard({
  t,
  d,
  ahead = false,
  inShift = false,
}: {
  t: Task;
  d: Day;
  ahead?: boolean;
  /** Listed under the name of its own shift, so the shift is not repeated on the card. */
  inShift?: boolean;
}) {
  const [panel, setPanel] = useState<Panel>(null);
  const { act, pending, error } = useTaskAction((r) => {
    setPanel(null);
    if (isDone(r)) toast.success("Đã xong.", { id: "saved", duration: 2000 });
  });
  const open = isLive(t);
  // Just after the shift: ticking something already done is still allowed.
  const grace = !!t.stopped_at && Date.now() < Date.parse(t.stopped_at) + 60 * 60_000;
  const locked = isLocked(t);
  const canTick =
    d.can_perform && isOpen(t) && !locked && (open || grace) && t.origin_date <= d.today;
  const asks = t.evidence_required || t.food;
  const away =
    t.origin_date !== d.today ||
    t.carry_count > 0 ||
    t.origin_slot !== d.now_slot ||
    (!!t.done_slot && t.done_slot !== t.origin_slot);
  const first = t.moves[0];
  const moved = t.moves.filter((m) => m.to_slot).length;
  const missing = unexplained(t);
  const addTo = missing || d.can_manage ? undefined : addReasonTo(t);
  return (
    <article
      className={`rounded-lg border border-l-4 p-3 ${cardTone(t, ahead)}`}
      aria-label={t.label}
    >
      <div className="flex items-start gap-3">
        <button
          type="button"
          aria-label={isDone(t) ? `Đã xong: ${t.label}` : `Đánh dấu xong: ${t.label}`}
          disabled={!canTick || pending}
          onClick={() => (asks ? setPanel("done") : act({ task: t.id, action: "done" }))}
          className={`mt-0.5 flex size-11 shrink-0 items-center justify-center rounded-lg border-2 ${isDone(t) ? "border-green-600 bg-green-600 text-white" : canTick ? "border-primary hover:bg-accent" : "border-muted bg-muted/50"}`}
        >
          {isDone(t) && <Check className="size-6" aria-hidden />}
        </button>
        <div className="min-w-0 flex-1">
          <p className={`font-medium ${isDone(t) ? "line-through decoration-1" : ""}`}>{t.label}</p>
          <p className="mt-1 flex flex-wrap items-center gap-1.5 text-xs">
            {t.status !== "pending" && (
              <span className={`${CHIP} ${STATUS[t.status].tone}`}>
                {t.status === "completed_early" && t.done_slot
                  ? `${SLOTS[t.done_slot]} làm trước`
                  : STATUS[t.status].label}
                {t.status === "in_progress" && t.started_name ? `: ${t.started_name}` : ""}
              </span>
            )}
            {isOpen(t) && !open && (
              <span className={`${CHIP} bg-red-100 text-red-900`}>
                Không xong trong ca, không được chuyển
              </span>
            )}
            {isOld(t) && (
              <span className={`${CHIP} bg-red-600 text-white`}>Tồn quá lâu, báo quản lý</span>
            )}
            {away && !ahead && !inShift && !(isOpen(t) && first) && (
              <span className={`${CHIP} bg-muted`}>
                Của {SLOTS[t.origin_slot].toLowerCase()}
                {t.origin_date !== d.today ? ` ${dm(t.origin_date)}` : ""}
              </span>
            )}
            {t.priority === "high" && isOpen(t) && (
              <span className={`${CHIP} bg-red-600 text-white`}>{PRIORITY.high}</span>
            )}
            {/* No hours on tasks, each shift has its own list (Owner 2026-12-28); late = its shift is over. */}
            {open && isLate(t) && (
              <span className="inline-flex items-center gap-1 font-semibold text-red-700">
                <Clock className="size-3.5" aria-hidden /> Quá hạn
              </span>
            )}
            {locked && (
              <span
                className={`${CHIP} inline-flex items-center gap-1 bg-slate-200 text-slate-900`}
              >
                <Clock className="size-3.5" aria-hidden /> Từ {hm(t.opens_at!)} mới làm
              </span>
            )}
            {t.evidence_required && isOpen(t) && (
              <span className="inline-flex items-center gap-1 text-muted-foreground">
                <Camera className="size-3.5" aria-hidden /> Cần ảnh
              </span>
            )}
            {t.food && isOpen(t) && (
              <span className="inline-flex items-center gap-1 text-muted-foreground">
                <Snowflake className="size-3.5" aria-hidden /> Nguyên liệu
              </span>
            )}
            {!t.transferable && open && (
              <span className="text-muted-foreground">Phải xong trong ca</span>
            )}
          </p>
          {t.assigned_name && isOpen(t) && (
            <p className="mt-1 text-sm">Phụ trách: {t.assigned_name}</p>
          )}
          {isDone(t) && (
            <p className="mt-1 text-sm text-muted-foreground">
              {t.done_name ?? "Quản lý xác nhận"} ·{" "}
              {t.done_slot && away ? `${SLOTS[t.done_slot].toLowerCase()} · ` : ""}
              {dmhm(t.done_at!)}
              {t.expires_at ? ` · dùng đến ${dmhm(t.expires_at)}` : ""}
            </p>
          )}
          {t.status === "blocked" && (
            <p className="mt-1 text-sm">
              <span className="text-muted-foreground">Lý do nhân viên báo: </span>
              {reasonText(t.block_reason)}
              {t.block_note ? `: ${t.block_note}` : ""}
              {t.blocked_name ? ` (${t.blocked_name})` : ""}
            </p>
          )}
          {isOpen(t) && first && (
            <p className="mt-1 text-sm">
              {SLOTS[first.from_slot]} {dm(first.from_date)} chưa xong.{" "}
              <span className="text-muted-foreground">
                {first.by_manager ? "Lý do quản lý ghi: " : "Lý do nhân viên báo: "}
              </span>
              {reasonText(first.reason)}
              {first.note ? ` (${first.note})` : ""}
              {open ? ` · đã chuyển ${moved} lần · tồn ${age(first.at)}` : ""}
            </p>
          )}
          {t.review_status !== "none" && (
            <p className="mt-1 text-sm">
              <span className="text-muted-foreground">Quản lý kết luận: </span>
              <span className={`${CHIP} inline-block ${REVIEW[t.review_status].tone}`}>
                {REVIEW[t.review_status].label}
              </span>
              {t.reviewed_at && t.review_note ? ` ${t.review_note}` : ""}
              {t.review_again ? " Quản lý sẽ xem lại." : ""}
            </p>
          )}
          {t.extra_reasons.map((x) => (
            <p key={x.at} className="mt-1 text-sm">
              <span className="text-muted-foreground">Bổ sung thêm: </span>
              {reasonText(x.reason)}
              {x.note ? ` (${x.note})` : ""}
            </p>
          ))}
          <div className="-mb-2 -ml-3 mt-0.5 flex flex-wrap">
            {d.can_perform && open && !locked && !ahead && !t.block_reason && (
              <Button
                size="sm"
                variant="ghost"
                className="min-h-10 px-3 font-medium text-primary"
                disabled={pending}
                onClick={() => setPanel(panel === "block" ? null : "block")}
              >
                Chưa làm được
              </Button>
            )}
            {d.can_perform && (missing || addTo) && (
              <Button
                size="sm"
                variant="ghost"
                className="min-h-10 px-3 font-medium text-primary"
                disabled={pending}
                onClick={() => setPanel(panel === "explain" ? null : "explain")}
              >
                {addTo ? "Bổ sung lý do" : "Ghi lý do"}
              </Button>
            )}
            <Button
              size="sm"
              variant="ghost"
              className="min-h-10 px-3 font-medium text-muted-foreground"
              onClick={() => setPanel("detail")}
              aria-label={`Chi tiết: ${t.label}`}
            >
              Chi tiết
            </Button>
          </div>
        </div>
      </div>
      {panel !== "detail" && error && <OperationError error={error} />}
      {panel === "done" && (
        <DonePanel t={t} pending={pending} onCancel={() => setPanel(null)} onSave={act} />
      )}
      {(panel === "block" || panel === "explain") && (
        <ReasonPanel
          t={t}
          action={panel}
          {...(panel === "explain" && missing ? { move: missing } : {})}
          {...(panel === "explain" && addTo ? { addTo } : {})}
          pending={pending}
          onCancel={() => setPanel(null)}
          onSave={act}
        />
      )}
      {panel === "detail" && (
        <TaskDialog
          t={t}
          d={d}
          pending={pending}
          error={error}
          act={act}
          canTick={canTick}
          onClose={() => setPanel(null)}
        />
      )}
    </article>
  );
}

type Save = (d: ActInput) => void;

function DonePanel({
  t,
  pending,
  onCancel,
  onSave,
}: {
  t: Task;
  pending: boolean;
  onCancel: () => void;
  onSave: Save;
}) {
  const [paths, setPaths] = useState<string[]>([]);
  const [note, setNote] = useState("");
  const [sop, setSop] = useState(false);
  return (
    <div className="mt-3 space-y-3 rounded-lg bg-muted/60 p-3 text-sm">
      {t.food && (
        <div className="space-y-2">
          {t.standard && (
            <p className="whitespace-pre-wrap">
              <b>Định mức / SOP:</b> {t.standard}
            </p>
          )}
          {t.shelf_hours && (
            <p>
              Dùng được {Number(t.shelf_hours).toLocaleString("vi-VN")} giờ sau khi làm, tức đến{" "}
              <b>{dmhm(new Date(Date.now() + t.shelf_hours * 3_600_000).toISOString())}</b>.
            </p>
          )}
          <label className="flex min-h-11 items-center gap-3">
            <input
              type="checkbox"
              className="size-6 shrink-0 accent-primary"
              checked={sop}
              onChange={(e) => setSop(e.target.checked)}
            />
            Đã làm đúng định mức, SOP và ghi hạn dùng lên hộp
          </label>
        </div>
      )}
      <div>
        <p className="mb-1">
          {t.evidence_required ? "Chụp ảnh (bắt buộc)" : "Ảnh (không bắt buộc)"}
        </p>
        <FileUpload kind="runs" id={t.run_id} onUploaded={(p) => setPaths((x) => [...x, p])} />
        {paths.length > 0 && <p className="text-green-800">Đã có {paths.length} ảnh.</p>}
      </div>
      <Textarea
        aria-label="Ghi chú"
        placeholder="Ghi chú (không bắt buộc)"
        maxLength={1000}
        value={note}
        onChange={(e) => setNote(e.target.value)}
      />
      <div className="flex gap-2">
        <Button
          className="min-h-11 flex-1"
          disabled={pending || (t.food && !sop) || (t.evidence_required && !paths.length)}
          onClick={() => onSave({ task: t.id, action: "done", note, paths, sop_ok: sop })}
        >
          {pending ? "Đang lưu…" : "Đã làm xong"}
        </Button>
        <Button className="min-h-11" variant="outline" onClick={onCancel}>
          Đóng
        </Button>
      </div>
    </div>
  );
}

function ReasonPanel({
  t,
  action,
  move,
  addTo,
  pending,
  onCancel,
  onSave,
}: {
  t: Task;
  action: "block" | "explain";
  move?: Move;
  /** Adds to the reason of this shift instead of giving the first one. */
  addTo?: number;
  pending: boolean;
  onCancel: () => void;
  onSave: Save;
}) {
  const [reason, setReason] = useState<keyof typeof REASONS | "">("");
  const [note, setNote] = useState("");
  const [paths, setPaths] = useState<string[]>([]);
  return (
    <div className="mt-3 space-y-3 rounded-lg bg-muted/60 p-3 text-sm">
      <fieldset className="space-y-1">
        <legend className="mb-1 font-medium">
          {addTo
            ? "Bổ sung thêm lý do gì? Lý do đã gửi vẫn giữ nguyên."
            : move
              ? `Vì sao ${SLOTS[move.from_slot].toLowerCase()} ${dm(move.from_date)} chưa xong?`
              : "Vì sao chưa làm được?"}
        </legend>
        {Object.entries(REASONS).map(([k, v]) => (
          <label
            key={k}
            className="flex min-h-11 items-center gap-3 rounded-md border bg-card px-3"
          >
            <input
              type="radio"
              name={`reason-${t.id}`}
              className="size-5 accent-primary"
              checked={reason === k}
              onChange={() => setReason(k as keyof typeof REASONS)}
            />
            {v}
          </label>
        ))}
      </fieldset>
      <Textarea
        aria-label="Ghi thêm"
        placeholder={reason === "other" ? "Ghi rõ lý do (bắt buộc)" : "Ghi thêm (không bắt buộc)"}
        maxLength={1000}
        value={note}
        onChange={(e) => setNote(e.target.value)}
      />
      <details>
        <summary className="min-h-10 cursor-pointer">Thêm ảnh ({paths.length})</summary>
        <FileUpload kind="runs" id={t.run_id} onUploaded={(p) => setPaths((x) => [...x, p])} />
      </details>
      <p className="text-xs">Gửi rồi thì không sửa được. Hãy xem lại trước khi gửi.</p>
      <div className="flex gap-2">
        <Button
          className="min-h-11 flex-1"
          disabled={pending || !reason || (reason === "other" && !note.trim())}
          onClick={() =>
            reason &&
            onSave({
              task: t.id,
              action,
              reason,
              note,
              paths,
              ...(move || addTo ? { seq: move?.seq ?? addTo } : {}),
            })
          }
        >
          {pending ? "Đang lưu…" : "Gửi lý do"}
        </Button>
        <Button className="min-h-11" variant="outline" onClick={onCancel}>
          Đóng
        </Button>
      </div>
    </div>
  );
}

function MoveLine({ m }: { m: Move }) {
  return (
    <li>
      <b>
        {SLOTS[m.from_slot]} {dm(m.from_date)}
      </b>{" "}
      {m.to_slot
        ? `chưa xong, chuyển sang ${SLOTS[m.to_slot].toLowerCase()} ${dm(m.to_date!)} (${dmhm(m.at)})`
        : `chưa xong, không chuyển tiếp (${dmhm(m.at)})`}
      <br />
      Lý do: {reasonText(m.reason)}
      {m.note ? ` (${m.note})` : ""}
      {m.reported_by ? ` · ${m.by_manager ? "quản lý ghi" : "người báo"}: ${m.reported_by}` : ""}
      {m.started_by ? ` · đang làm: ${m.started_by}` : ""}
      {m.paths.map((p) => (
        <PrivateFile key={p} path={p} />
      ))}
    </li>
  );
}
export function Moves({ moves }: { moves: Move[] }) {
  if (!moves.length) return null;
  return (
    <ol className="space-y-2 border-l-2 border-amber-300 pl-3 text-sm">
      {moves.map((m) => (
        <MoveLine key={m.seq} m={m} />
      ))}
    </ol>
  );
}

function TaskDialog({
  t,
  d,
  pending,
  error,
  act,
  canTick,
  onClose,
}: {
  t: Task;
  d: Day;
  pending: boolean;
  error: string;
  act: Save;
  canTick: boolean;
  onClose: () => void;
}) {
  const { access } = useAuth();
  const fetch = useServerFn(getTaskHistory);
  const h = useQuery({
    queryKey: ["v1-checklist-history", access?.userId, t.id, t.status, t.reviewed_at],
    queryFn: () => fetch({ data: { task: t.id } }),
    retry: false,
  });
  const [who, setWho] = useState(t.assigned_to ?? "");
  const [note, setNote] = useState("");
  const [withNote, setWithNote] = useState(false);
  // Points of "Tick xong nhưng chưa làm". Not for one's own tick, nor when a manager confirmed it without a doer.
  const falseTick = t.done_name && !t.mine ? reportPoints(t, "ticked", d.report_rules) : null;
  const cost = taskCost(t, d.report_rules);
  const fault = `bị tính lỗi${cost ? `, mỗi bạn trừ ${cost} điểm` : ""}`;
  return (
    <Dialog open onOpenChange={(o) => !o && onClose()}>
      <DialogContent className="max-h-[90vh] overflow-y-auto sm:max-w-lg">
        <DialogTitle>{t.label}</DialogTitle>
        <DialogDescription>
          {SLOTS[t.origin_slot]} {dm(t.origin_date)} · {PRIORITY[t.priority]}
          {t.category ? ` · ${t.category}` : ""} ·{" "}
          {t.transferable ? "được chuyển ca" : "phải xong trong ca"}
        </DialogDescription>
        <OperationError error={error} />
        {t.guide && (
          <section className="text-sm">
            <h3 className="font-medium">Cách làm</h3>
            <p className="whitespace-pre-wrap">{t.guide}</p>
          </section>
        )}
        {t.food && t.standard && (
          <section className="text-sm">
            <h3 className="font-medium">Định mức / SOP</h3>
            <p className="whitespace-pre-wrap">{t.standard}</p>
          </section>
        )}
        {isDone(t) && (
          <section className="space-y-1 text-sm">
            <p>
              <b>Người làm:</b> {t.done_name ?? "Quản lý xác nhận đã làm"} ·{" "}
              {t.done_slot && SLOTS[t.done_slot].toLowerCase()} · {dmhm(t.done_at!)}
            </p>
            {t.first_name && t.first_name !== t.done_name && (
              <p>
                <b>Người làm ban đầu:</b> {t.first_name}
              </p>
            )}
            {t.done_note && <p className="whitespace-pre-wrap">Ghi chú: {t.done_note}</p>}
            {t.evidence_paths.map((p) => (
              <PrivateFile key={p} path={p} />
            ))}
          </section>
        )}
        {canTick && !t.food && !t.evidence_required && (
          <section>
            {withNote ? (
              <DonePanel t={t} pending={pending} onCancel={() => setWithNote(false)} onSave={act} />
            ) : (
              <Button variant="outline" onClick={() => setWithNote(true)}>
                Đã làm xong, kèm ghi chú hoặc ảnh
              </Button>
            )}
          </section>
        )}
        {canUndo(t, d) && (
          <Button
            variant="outline"
            disabled={pending}
            onClick={() => act({ task: t.id, action: "undo" })}
          >
            Bỏ tick (tick nhầm)
          </Button>
        )}
        {d.can_assign && (
          <section className="space-y-2 rounded-lg border p-3 text-sm">
            <label className="block space-y-1">
              <span className="font-medium">Người phụ trách</span>
              <select className={SELECT} value={who} onChange={(e) => setWho(e.target.value)}>
                <option value="">Cả ca</option>
                {t.assigned_to && !d.staff.some((s) => s.id === t.assigned_to) && (
                  <option value={t.assigned_to}>{t.assigned_name}</option>
                )}
                {d.staff.map((s) => (
                  <option key={s.id} value={s.id}>
                    {s.name}
                  </option>
                ))}
              </select>
            </label>
            <Button
              size="sm"
              variant="outline"
              disabled={pending || who === (t.assigned_to ?? "")}
              onClick={() => act({ task: t.id, action: "assign", employee: who || null })}
            >
              Lưu người phụ trách
            </Button>
          </section>
        )}
        {d.can_manage && (isDone(t) || isOpen(t)) && (
          <section className="space-y-2 rounded-lg border p-3 text-sm">
            <h3 className="font-medium">Dành cho Quản lý</h3>
            <Textarea
              aria-label="Lý do của quản lý"
              placeholder={
                isDone(t) && falseTick
                  ? "Lý do (chỉ cần ghi khi làm rồi nhưng chưa đạt)"
                  : isOpen(t)
                    ? "Lý do hủy (không bắt buộc)"
                    : "Lý do (bắt buộc)"
              }
              maxLength={1000}
              value={note}
              onChange={(e) => setNote(e.target.value)}
            />
            {isDone(t) ? (
              <>
                {falseTick && (
                  <>
                    <Button
                      variant="destructive"
                      className="h-auto min-h-11 w-full whitespace-normal py-2"
                      disabled={pending}
                      onClick={() =>
                        // Owner 2026-12-29: "Chưa làm" is the reason, so nothing has to be typed.
                        act({
                          task: t.id,
                          action: "reject",
                          note: note.trim() || "Chưa làm",
                          report: true,
                        })
                      }
                    >
                      Chưa làm: trừ {t.done_name} {falseTick} điểm
                    </Button>
                    <p className="text-xs text-muted-foreground">
                      App lập biên bản “Tick xong nhưng chưa làm” và mở lại việc. Các bạn khác trong
                      ca không bị trừ.
                    </p>
                  </>
                )}
                <Button
                  variant={falseTick ? "outline" : "destructive"}
                  className="h-auto min-h-11 w-full whitespace-normal py-2"
                  disabled={pending || !note.trim()}
                  onClick={() => act({ task: t.id, action: "reject", note })}
                >
                  {falseTick ? "Làm rồi nhưng chưa đạt: mở lại việc" : "Không đạt, mở lại việc"}
                </Button>
                <p className="text-xs text-muted-foreground">
                  {falseTick
                    ? `Không lập biên bản. Nếu do chính ca đó tick thì cả ca ${fault}. Sửa lại được ở tab “Việc tồn đọng”.`
                    : `Dùng khi đã tick nhưng thực tế chưa làm hoặc chưa đạt. Nếu do chính ca đó tick thì ${fault}. Sửa lại được ở tab “Việc tồn đọng”.`}
                </p>
              </>
            ) : (
              <Button
                size="sm"
                variant="outline"
                disabled={pending}
                onClick={() => act({ task: t.id, action: "cancel", note })}
              >
                Hủy việc này
              </Button>
            )}
          </section>
        )}
        <section className="space-y-2 text-sm">
          <h3 className="font-medium">Lịch sử</h3>
          {h.isPending ? (
            <p>Đang tải…</p>
          ) : h.error ? (
            <OperationError error={h.error.message} />
          ) : (
            <>
              <Moves moves={h.data.moves} />
              <ul className="space-y-1">
                <li>
                  {dmhm(h.data.created_at)} · mở checklist
                  {h.data.created_by ? ` (${h.data.created_by})` : ""}
                </li>
                {h.data.events.map((e, i) => (
                  <li key={i}>
                    {dmhm(e.at)} · <b>{e.by}</b> {EVENT[e.action] ?? e.action}
                    {e.action === "assign" ? `: ${e.detail["to"] ?? "cả ca"}` : ""}
                    {e.action === "review" && e.detail["decision"]
                      ? `: ${e.detail["from"] ? `đổi từ “${REVIEW[e.detail["from"] as "done"]?.label ?? ""}” thành ` : ""}“${REVIEW[e.detail["decision"] as "done"]?.label ?? ""}”`
                      : ""}
                    {e.detail["reason"] ? `: ${reasonText(String(e.detail["reason"]))}` : ""}
                    {e.detail["done_by"] ? ` (người đã tick: ${e.detail["done_by"]})` : ""}
                    {e.detail["note"] ? ` · ${e.detail["note"]}` : ""}
                  </li>
                ))}
              </ul>
            </>
          )}
        </section>
      </DialogContent>
    </Dialog>
  );
}
