import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useAuth } from "./AuthProvider";
import { useChecklistDay } from "./ChecklistDay";
import { LoadError } from "./LoadError";
import { FileUpload, OperationError, PrivateFile } from "./OperationalUI";
import { Button } from "./ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";
import { Input } from "./ui/input";
import { Textarea } from "./ui/textarea";
import { decideInitiative, getInitiative, submitInitiative } from "@/lib/checklist.functions";
import {
  dm,
  dmhm,
  INITIATIVE,
  SLOTS,
  type InitiativeCategory,
  type InitiativeInput,
  type InitiativeItem,
  type Slot,
  type Task,
} from "@/lib/checklist";
import { localDate } from "@/lib/performance";
import { addDays } from "@/lib/schedule";

const SELECT = "h-11 w-full rounded-md border bg-background px-3";
const STATE = {
  pending: ["Chờ duyệt", "bg-violet-100 text-violet-900"],
  approved: ["Đã duyệt", "bg-green-100 text-green-900"],
  rejected: ["Từ chối", "bg-red-100 text-red-900"],
} as const;

function useInitiativeWrite<T>(action: (d: T) => Promise<unknown>, onSaved?: () => void) {
  const client = useQueryClient();
  const [error, setError] = useState("");
  const m = useMutation({
    mutationFn: action,
    onSuccess: async () => {
      setError("");
      await Promise.all(
        ["v1-initiative", "v1-checklist-day", "v1-checklist-report", "v1-inbox"].map((k) =>
          client.invalidateQueries({ queryKey: [k] }),
        ),
      );
      onSaved?.();
    },
    onError: (e) => setError(e instanceof Error ? e.message : "Không lưu được."),
  });
  return { run: m.mutate, pending: m.isPending, error };
}

/** With a task: work already done for another shift. Without: anything outside the checklist. */
export function InitiativeForm({
  store,
  task,
  onClose,
}: {
  store: string;
  task?: Task;
  onClose: () => void;
}) {
  const today = localDate();
  const [id] = useState(() => crypto.randomUUID());
  const [date, setDate] = useState(task?.done_date ?? today);
  const day = useChecklistDay(store);
  const [picked, setSlot] = useState<Slot | null>(task?.done_slot ?? null);
  const slot = picked ?? day.data?.now_slot ?? "morning";
  const [category, setCategory] = useState<InitiativeCategory>(
    task ? "early_work" : "extra_cleaning",
  );
  const [content, setContent] = useState(task ? `Làm giúp: ${task.label}` : "");
  const [points, setPoints] = useState("3");
  const [paths, setPaths] = useState<string[]>([]);
  const submit = useServerFn(submitInitiative);
  const save = useInitiativeWrite((data: InitiativeInput) => submit({ data }), onClose);
  return (
    <Dialog open onOpenChange={(o) => !o && !save.pending && onClose()}>
      <DialogContent className="max-h-[90vh] overflow-y-auto sm:max-w-lg">
        <DialogTitle>Ghi nhận điểm chủ động</DialogTitle>
        <DialogDescription>
          Dành cho việc bạn tự làm thêm, không phải việc trong ca của bạn. Quản lý duyệt rồi mới
          được cộng điểm.
        </DialogDescription>
        <form
          className="space-y-4"
          onSubmit={(e) => {
            e.preventDefault();
            save.run({
              id,
              store,
              date,
              slot,
              category,
              content,
              points: Number(points),
              paths,
              ...(task ? { task: task.id } : {}),
            });
          }}
        >
          {!task && (
            <div className="grid grid-cols-2 gap-3">
              <label className="space-y-1 text-sm">
                <span>Ngày làm</span>
                <Input
                  type="date"
                  className="h-11"
                  required
                  min={addDays(today, -7)}
                  max={today}
                  value={date}
                  onChange={(e) => setDate(e.target.value)}
                />
              </label>
              <label className="space-y-1 text-sm">
                <span>Ca làm</span>
                <select
                  className={SELECT}
                  value={slot}
                  onChange={(e) => setSlot(e.target.value as Slot)}
                >
                  {Object.entries(SLOTS).map(([k, v]) => (
                    <option key={k} value={k}>
                      {v}
                    </option>
                  ))}
                </select>
              </label>
            </div>
          )}
          <label className="block space-y-1 text-sm">
            <span>Loại việc</span>
            <select
              className={SELECT}
              value={category}
              onChange={(e) => setCategory(e.target.value as InitiativeCategory)}
            >
              {Object.entries(INITIATIVE).map(([k, v]) => (
                <option key={k} value={k}>
                  {v}
                </option>
              ))}
            </select>
          </label>
          <label className="block space-y-1 text-sm">
            <span>Bạn đã làm gì?</span>
            <Textarea
              required
              maxLength={1000}
              value={content}
              onChange={(e) => setContent(e.target.value)}
            />
          </label>
          <label className="block space-y-1 text-sm">
            <span>Điểm đề xuất (1–10)</span>
            <Input
              type="number"
              inputMode="numeric"
              className="h-11 max-w-28"
              min={1}
              max={10}
              required
              value={points}
              onChange={(e) => setPoints(e.target.value)}
            />
          </label>
          <div className="text-sm">
            <p className="mb-1">Ảnh (không bắt buộc)</p>
            <FileUpload
              kind="initiative"
              id={id}
              store={store}
              onUploaded={(p) => setPaths((x) => [...x, p])}
            />
            {paths.length > 0 && <p className="text-green-800">Đã có {paths.length} ảnh.</p>}
          </div>
          <OperationError error={save.error} />
          <Button className="min-h-11 w-full" disabled={save.pending || !content.trim()}>
            {save.pending ? "Đang gửi…" : "Gửi Quản lý duyệt"}
          </Button>
        </form>
      </DialogContent>
    </Dialog>
  );
}

export function InitiativePoints({ store }: { store: string }) {
  const { access } = useAuth();
  const [month, setMonth] = useState(localDate().slice(0, 7));
  const [person, setPerson] = useState("");
  const [add, setAdd] = useState(false);
  const fetch = useServerFn(getInitiative);
  const q = useQuery({
    queryKey: ["v1-initiative", access?.userId, store, month],
    queryFn: () => fetch({ data: { store, month } }),
    enabled: !!access && !!store && store !== "all",
    retry: false,
  });
  if (q.isPending) return <p role="status">Đang tải…</p>;
  if (q.error) return <LoadError text={q.error.message} onRetry={() => void q.refetch()} />;
  const d = q.data;
  const items = d.items.filter((i) => !person || i.employee_id === person);
  const people = [...new Map(d.items.map((i) => [i.employee_id, i.name])).entries()];
  return (
    <>
      <div className="mb-4 flex flex-wrap items-end gap-3">
        <label className="space-y-1 text-sm">
          <span>Tháng</span>
          <Input
            type="month"
            className="h-11"
            value={month}
            onChange={(e) => e.target.value && setMonth(e.target.value)}
          />
        </label>
        {d.has_employee && (
          <Button className="min-h-11" onClick={() => setAdd(true)}>
            Gửi ghi nhận mới
          </Button>
        )}
      </div>
      {d.has_employee && (
        <section className="mb-4 rounded-xl border bg-card p-4">
          <p className="text-sm text-muted-foreground">
            Điểm chủ động đã duyệt của bạn tháng {Number(month.slice(5))}
          </p>
          <p className="text-3xl font-bold tabular-nums">{d.my_points}</p>
          <p className="text-xs text-muted-foreground">
            Điểm này được ghi riêng, chưa tính vào điểm KPI hay tiền thưởng.
          </p>
        </section>
      )}
      {d.sees_all && d.totals.length > 0 && (
        <section className="mb-4 rounded-xl border bg-card p-4" aria-label="Tổng điểm từng người">
          <h2 className="mb-2 font-semibold">Tổng điểm đã duyệt trong tháng</h2>
          <ul className="divide-y text-sm">
            {d.totals.map((x) => (
              <li key={x.id} className="flex justify-between py-2">
                <button
                  type="button"
                  className="text-primary underline"
                  onClick={() => setPerson(person === x.id ? "" : x.id)}
                >
                  {x.name}
                </button>
                <span>
                  <b>{x.points}</b> điểm · {x.count} lần
                </span>
              </li>
            ))}
          </ul>
        </section>
      )}
      {d.sees_all && people.length > 1 && (
        <select
          aria-label="Lọc nhân viên"
          className={`${SELECT} mb-3 sm:max-w-xs`}
          value={person}
          onChange={(e) => setPerson(e.target.value)}
        >
          <option value="">Tất cả nhân viên</option>
          {people.map(([id, name]) => (
            <option key={id} value={id}>
              {name}
            </option>
          ))}
        </select>
      )}
      <div className="space-y-3">
        {items.map((i) => (
          <InitiativeCard key={i.id} i={i} canDecide={d.can_decide} owner={!!access?.owner} />
        ))}
        {!items.length && (
          <p className="rounded-xl border p-6 text-center text-muted-foreground">
            Tháng này chưa có ghi nhận nào.
          </p>
        )}
      </div>
      {add && <InitiativeForm store={store} onClose={() => setAdd(false)} />}
    </>
  );
}

function InitiativeCard({
  i,
  canDecide,
  owner,
}: {
  i: InitiativeItem;
  canDecide: boolean;
  owner: boolean;
}) {
  const [points, setPoints] = useState(String(i.proposed));
  const [note, setNote] = useState("");
  const decide = useServerFn(decideInitiative);
  const save = useInitiativeWrite(
    (data: { id: string; approve: boolean; points?: number; note: string }) => decide({ data }),
  );
  return (
    <article className="space-y-2 rounded-xl border bg-card p-4 text-sm">
      <p className="flex flex-wrap items-center justify-between gap-2">
        <b className="text-base">{i.name}</b>
        <span className={`rounded-full px-2 py-0.5 text-xs font-medium ${STATE[i.status][1]}`}>
          {STATE[i.status][0]}
        </span>
      </p>
      <p className="text-muted-foreground">
        {SLOTS[i.slot]} {dm(i.date)} · {INITIATIVE[i.category]}
      </p>
      <p className="whitespace-pre-wrap">{i.content}</p>
      {i.task && (
        <p>
          Việc trong checklist: {i.task}
          {i.task_slot ? ` (của ${SLOTS[i.task_slot].toLowerCase()})` : ""}
        </p>
      )}
      <p>
        Đề xuất <b>{i.proposed}</b> điểm
        {i.approved !== null && (
          <>
            {" "}
            · được duyệt <b>{i.approved}</b> điểm
          </>
        )}
      </p>
      {i.paths.map((p) => (
        <PrivateFile key={p} path={p} />
      ))}
      {i.decided_at && (
        <p className="text-muted-foreground">
          {i.decided_by} · {dmhm(i.decided_at)}
          {i.note ? ` · ${i.note}` : ""}
        </p>
      )}
      {canDecide && i.status === "pending" && (owner || !i.mine) && (
        <div className="space-y-2 rounded-lg bg-muted/60 p-3">
          <div className="flex gap-2">
            <Input
              type="number"
              aria-label={`Điểm duyệt cho ${i.name}`}
              className="h-11 w-20"
              min={1}
              max={10}
              value={points}
              onChange={(e) => setPoints(e.target.value)}
            />
            <Input
              aria-label="Ghi chú duyệt"
              className="h-11 flex-1"
              placeholder="Ghi chú (bắt buộc khi từ chối)"
              maxLength={1000}
              value={note}
              onChange={(e) => setNote(e.target.value)}
            />
          </div>
          <OperationError error={save.error} />
          <div className="flex gap-2">
            <Button
              className="min-h-11 flex-1"
              disabled={save.pending || !(Number(points) >= 1 && Number(points) <= 10)}
              onClick={() => save.run({ id: i.id, approve: true, points: Number(points), note })}
            >
              Duyệt {points} điểm
            </Button>
            <Button
              className="min-h-11"
              variant="outline"
              disabled={save.pending || !note.trim()}
              onClick={() => save.run({ id: i.id, approve: false, note })}
            >
              Từ chối
            </Button>
          </div>
        </div>
      )}
    </article>
  );
}
