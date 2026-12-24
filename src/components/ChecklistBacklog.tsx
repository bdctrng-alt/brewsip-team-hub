import { useState } from "react";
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
import { age, dm, dmhm, isDone, isOpen, REVIEW, SLOTS, STATUS, type Task } from "@/lib/checklist";
import { localDate } from "@/lib/performance";
import { vnd } from "@/lib/revenue";
import { addDays } from "@/lib/schedule";

const VIEWS = { review: "Chờ xác nhận lý do", open: "Còn tồn", all: "Tất cả" } as const;

/** Every task a shift did not finish: why, who had it first, who did it in the end. */
export function ChecklistBacklog({ store }: { store: string }) {
  const { access } = useAuth();
  const today = localDate();
  const [from, setFrom] = useState(addDays(today, -7));
  const [to, setTo] = useState(today);
  const [view, setView] = useState<keyof typeof VIEWS | "">("");
  const fetch = useServerFn(getChecklistBacklog);
  const q = useQuery({
    queryKey: ["v1-checklist-backlog", access?.userId, store, from, to],
    queryFn: () => fetch({ data: { store, from, to } }),
    enabled: !!access && !!store && store !== "all" && !!from && !!to,
    retry: false,
  });
  if (q.isPending) return <p role="status">Đang tải…</p>;
  if (q.error) return <LoadError text={q.error.message} onRetry={() => void q.refetch()} />;
  const waiting = q.data.tasks.filter((t) => t.review_status === "pending");
  const stuck = q.data.tasks.filter(isOpen);
  // Opens on what needs a decision; falls back to everything when nothing does.
  const shown = view || (waiting.length ? "review" : "all");
  const list = shown === "review" ? waiting : shown === "open" ? stuck : q.data.tasks;
  return (
    <>
      <div className="mb-3 flex flex-wrap gap-2">
        {Object.entries(VIEWS).map(([k, v]) => (
          <Button
            key={k}
            size="sm"
            className="min-h-10"
            variant={shown === k ? "default" : "outline"}
            onClick={() => setView(k as keyof typeof VIEWS)}
          >
            {v} (
            {k === "review" ? waiting.length : k === "open" ? stuck.length : q.data.tasks.length})
          </Button>
        ))}
      </div>
      <div className="mb-4 grid max-w-md grid-cols-2 gap-3">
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
      </div>
      <div className="space-y-3">
        {list.map((t) => (
          <BacklogCard key={t.id} t={t} canManage={q.data.can_manage} />
        ))}
        {!list.length && (
          <p className="rounded-xl border p-6 text-center text-muted-foreground">
            {shown === "review"
              ? "Không có việc nào chờ bạn xác nhận."
              : "Không có việc tồn đọng trong khoảng ngày này."}
          </p>
        )}
      </div>
    </>
  );
}

function BacklogCard({ t, canManage }: { t: Task; canManage: boolean }) {
  const { act, pending, error } = useTaskAction();
  const [note, setNote] = useState("");
  const [again, setAgain] = useState(false);
  const waiting = t.review_status === "pending";
  const review = (decision: "objective" | "subjective" | "done") =>
    act({ task: t.id, action: "review", decision, note });
  const missed = t.moves[0];
  // Before the first hand-over: later names belong to the shifts that took it over.
  const first =
    (missed ? (missed.assigned_to ?? missed.started_by) : t.assigned_name) ??
    `cả ${SLOTS[t.origin_slot].toLowerCase()}`;
  return (
    <article
      className={`space-y-2 rounded-xl border bg-card p-4 text-sm ${waiting ? "border-violet-400" : ""}`}
      aria-label={t.label}
    >
      <p className="flex flex-wrap items-center gap-2">
        <b className="mr-auto text-base">{t.label}</b>
        <span className={`rounded-full px-2 py-0.5 text-xs font-medium ${STATUS[t.status].tone}`}>
          {STATUS[t.status].label}
        </span>
        {t.review_status !== "none" && (
          <span
            className={`rounded-full px-2 py-0.5 text-xs font-medium ${REVIEW[t.review_status].tone}`}
          >
            {REVIEW[t.review_status].label}
          </span>
        )}
      </p>
      <p>
        Của{" "}
        <b>
          {SLOTS[t.origin_slot].toLowerCase()} {dm(t.origin_date)}
        </b>
        {isOpen(t) && missed && (
          <>
            {" "}
            ·{" "}
            {t.stopped_at
              ? "đã dừng, không chuyển ca nữa"
              : `đang ở ${SLOTS[t.holder_slot].toLowerCase()} ${dm(t.holder_date)}`}{" "}
            · tồn {age(missed.at)}
          </>
        )}
      </p>
      <p>
        Người phụ trách ban đầu: {first}
        {isDone(t) && (
          <>
            {" "}
            · Người hoàn thành: <b>{t.done_name ?? "quản lý xác nhận"}</b> (
            {t.done_slot ? `${SLOTS[t.done_slot].toLowerCase()}, ` : ""}
            {dmhm(t.done_at!)})
          </>
        )}
      </p>
      <Moves moves={t.moves} />
      <p className="rounded-lg bg-muted/60 p-2 text-xs">
        Tham khảo ca đó: doanh thu{" "}
        {t.shift_revenue === null || t.shift_revenue === undefined
          ? "chưa nhập"
          : vnd(t.shift_revenue)}
        {t.shift_busy ? " · có báo khách đông" : ""}
        {t.shift_note ? ` · ghi chú: ${t.shift_note}` : ""}
      </p>
      {t.reviewed_at && (
        <p className="text-muted-foreground">
          {t.reviewed_name} xác nhận lúc {dmhm(t.reviewed_at)}
          {t.review_note ? ` · ${t.review_note}` : ""}
        </p>
      )}
      {t.review_status === "subjective" && (
        <p>
          Muốn trừ điểm thì{" "}
          <Link to="/vi-pham" className="text-primary underline">
            lập biên bản vi phạm
          </Link>
          . Hệ thống không tự trừ.
        </p>
      )}
      {canManage && !waiting && ["objective", "subjective"].includes(t.review_status) && !again && (
        <Button size="sm" variant="outline" className="min-h-10" onClick={() => setAgain(true)}>
          Sửa xác nhận
        </Button>
      )}
      {canManage && (waiting || again) && (
        <div className="space-y-2 rounded-lg bg-muted/60 p-3">
          <Textarea
            aria-label="Ghi chú xác nhận"
            placeholder="Ghi chú (bắt buộc khi chọn Chủ quan)"
            maxLength={1000}
            value={note}
            onChange={(e) => setNote(e.target.value)}
          />
          <OperationError error={error} />
          <div className="flex flex-wrap gap-2">
            <Button
              className="min-h-11"
              disabled={pending}
              onClick={() => {
                review("objective");
                setAgain(false);
              }}
            >
              Khách quan, không trừ
            </Button>
            <Button
              className="min-h-11"
              variant="destructive"
              disabled={pending || !note.trim()}
              onClick={() => {
                review("subjective");
                setAgain(false);
              }}
            >
              Chủ quan
            </Button>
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
        </div>
      )}
    </article>
  );
}
