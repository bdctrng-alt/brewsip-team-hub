import { useEffect, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useAuth } from "./AuthProvider";
import { LoadError } from "./LoadError";
import { FileUpload, OperationError, PrivateFile } from "./OperationalUI";
import { Button } from "./ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";
import { Input } from "./ui/input";
import { Textarea } from "./ui/textarea";
import { awardInitiative, getInitiative, revokeInitiative } from "@/lib/checklist.functions";
import {
  dm,
  dmhm,
  INITIATIVE,
  SLOTS,
  type InitiativeCategory,
  type InitiativeData,
  type InitiativeInput,
  type InitiativeItem,
  type InitiativeWaiting,
  type Slot,
} from "@/lib/checklist";
import { isJumping } from "@/lib/jump";
import { localDate } from "@/lib/performance";
import { addDays } from "@/lib/schedule";

const SELECT = "h-11 w-full rounded-md border bg-background px-3";
const STATE = {
  approved: ["Đã cộng", "bg-green-100 text-green-900"],
  skipped: ["Không cộng", "bg-slate-100 text-slate-800"],
  revoked: ["Đã thu hồi", "bg-red-100 text-red-900"],
} as const;

function useInitiativeWrite<T>(action: (d: T) => Promise<unknown>, onSaved?: () => void) {
  const client = useQueryClient();
  const [error, setError] = useState("");
  const m = useMutation({
    mutationFn: action,
    onSuccess: async () => {
      setError("");
      await Promise.all(
        ["v1-initiative", "v1-checklist-report", "v1-inbox", "v1-bonus", "v1-staff-scores"].map(
          (k) => client.invalidateQueries({ queryKey: [k] }),
        ),
      );
      onSaved?.();
    },
    onError: (e) => setError(e instanceof Error ? e.message : "Không lưu được."),
  });
  return { run: m.mutate, pending: m.isPending, error };
}

/** "Điểm chủ động", Quản lý and above only: staff are not told about these points (Owner 2026-12-24). */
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
  // Tổng quan counts the last 7 days: early in a month what waits may be in the month before.
  const none = q.data?.waiting.length === 0;
  useEffect(() => {
    const today = localDate();
    if (none && isJumping("initiative") && month === today.slice(0, 7))
      setMonth(addDays(today, -6).slice(0, 7));
  }, [none, month]);
  if (q.isPending) return <p role="status">Đang tải…</p>;
  if (q.error) return <LoadError text={q.error.message} onRetry={() => void q.refetch()} />;
  const d = q.data;
  const of = <T extends { employee_id: string }>(l: T[]) =>
    l.filter((i) => !person || i.employee_id === person);
  const waiting = of(d.waiting);
  const items = of(d.items);
  const people = [
    ...new Map([...d.waiting, ...d.items].map((i) => [i.employee_id, i.name])).entries(),
  ];
  return (
    <>
      <p className="mb-4 rounded-lg bg-muted p-3 text-sm">
        Chỉ Quản lý trở lên thấy mục này. Nhân viên tick xong việc không tự được điểm, bạn xem rồi
        mới cộng. Điểm này cộng vào điểm KPI của tháng, tổng có thể vượt 100.
      </p>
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
        {people.length > 1 && (
          <label className="space-y-1 text-sm">
            <span>Nhân viên</span>
            <select className={SELECT} value={person} onChange={(e) => setPerson(e.target.value)}>
              <option value="">Tất cả</option>
              {people.map(([id, name]) => (
                <option key={id} value={id}>
                  {name}
                </option>
              ))}
            </select>
          </label>
        )}
        <Button className="min-h-11" variant="outline" onClick={() => setAdd(true)}>
          Cộng điểm cho việc khác
        </Button>
      </div>
      <section
        className="mb-5"
        aria-label="Việc làm giúp ca khác, chờ bạn xem"
        data-jump={waiting.length ? "initiative" : undefined}
      >
        <h2 className="mb-2 font-semibold">
          Việc làm giúp ca khác, chờ bạn xem ({waiting.length})
        </h2>
        <div className="space-y-3">
          {waiting.map((w) => (
            <WaitingCard key={w.task_id} w={w} store={store} />
          ))}
          {!waiting.length && (
            <p className="rounded-xl border p-4 text-sm text-muted-foreground">
              Không có việc nào chờ xem.
            </p>
          )}
        </div>
      </section>
      {d.totals.length > 0 && (
        <section className="mb-5 rounded-xl border bg-card p-4" aria-label="Tổng điểm từng người">
          <h2 className="mb-2 font-semibold">Tổng điểm trong tháng</h2>
          <ul className="divide-y text-sm">
            {d.totals.map((x) => (
              <li key={x.id} className="flex justify-between py-2">
                <span>{x.name}</span>
                <span>
                  <b>{x.points}</b> điểm · {x.count} lần
                </span>
              </li>
            ))}
          </ul>
        </section>
      )}
      <section aria-label="Đã xem trong tháng">
        <h2 className="mb-2 font-semibold">Đã xem trong tháng ({items.length})</h2>
        <div className="space-y-3">
          {items.map((i) => (
            <InitiativeCard key={i.id} i={i} store={store} />
          ))}
        </div>
      </section>
      {add && <AwardForm store={store} staff={d.staff} onClose={() => setAdd(false)} />}
    </>
  );
}

function WaitingCard({ w, store }: { w: InitiativeWaiting; store: string }) {
  return (
    <article className="space-y-2 rounded-xl border bg-card p-4 text-sm" aria-label={w.label}>
      <p className="text-base font-semibold">{w.label}</p>
      <p>
        <b>{w.name}</b> làm {w.early ? "trước" : "tiếp"} cho {SLOTS[w.origin_slot].toLowerCase()}{" "}
        {dm(w.origin_date)}
      </p>
      <p className="text-muted-foreground">
        Làm trong {SLOTS[w.slot].toLowerCase()}, xong {dmhm(w.done_at)}
        {w.note ? ` · ${w.note}` : ""}
      </p>
      {w.paths.map((p) => (
        <PrivateFile key={p} path={p} />
      ))}
      <GivePoints
        store={store}
        task={w.task_id}
        label={w.label}
        name={w.name}
        category={w.early ? "early_work" : "help_colleague"}
        skip
      />
    </article>
  );
}
function GivePoints({
  store,
  task,
  label,
  name,
  category,
  skip = false,
}: {
  store: string;
  task: string;
  label: string;
  name: string;
  category: InitiativeCategory;
  skip?: boolean;
}) {
  const [id] = useState(() => crypto.randomUUID());
  const [points, setPoints] = useState("3");
  const award = useServerFn(awardInitiative);
  const save = useInitiativeWrite((data: InitiativeInput) => award({ data }));
  const give = (n: number | null) =>
    save.run({
      id,
      store,
      task,
      category,
      content: label,
      points: n,
      paths: [],
      note: "",
    });
  return (
    <>
      <OperationError error={save.error} />
      <div className="flex flex-wrap items-center gap-2">
        <Input
          type="number"
          inputMode="numeric"
          aria-label={`Số điểm cho ${name}`}
          className="h-11 w-20"
          min={1}
          max={10}
          value={points}
          onChange={(e) => setPoints(e.target.value)}
        />
        <Button
          className="min-h-11 flex-1"
          disabled={save.pending || !valid(points)}
          onClick={() => give(Number(points))}
        >
          Cộng {valid(points) ? points : ""} điểm
        </Button>
        {skip && (
          <Button
            className="min-h-11"
            variant="outline"
            disabled={save.pending}
            onClick={() => give(null)}
          >
            Không cộng
          </Button>
        )}
      </div>
    </>
  );
}
const valid = (points: string) => /^([1-9]|10)$/.test(points);

/** Anything outside the checklist a manager saw. */
function AwardForm({
  store,
  staff,
  onClose,
}: {
  store: string;
  staff: InitiativeData["staff"];
  onClose: () => void;
}) {
  const today = localDate();
  const [id] = useState(() => crypto.randomUUID());
  const [employee, setEmployee] = useState("");
  const [date, setDate] = useState(today);
  const [slot, setSlot] = useState<Slot>("morning");
  const [category, setCategory] = useState<InitiativeCategory>("extra_cleaning");
  const [content, setContent] = useState("");
  const [points, setPoints] = useState("3");
  const [paths, setPaths] = useState<string[]>([]);
  const award = useServerFn(awardInitiative);
  const save = useInitiativeWrite((data: InitiativeInput) => award({ data }), onClose);
  return (
    <Dialog open onOpenChange={(o) => !o && !save.pending && onClose()}>
      <DialogContent className="max-h-[90vh] overflow-y-auto sm:max-w-lg">
        <DialogTitle>Cộng điểm chủ động</DialogTitle>
        <DialogDescription>
          Cho việc nhân viên tự làm thêm ngoài checklist. Nhân viên không thấy điểm này.
        </DialogDescription>
        <form
          className="space-y-4"
          onSubmit={(e) => {
            e.preventDefault();
            save.run({
              id,
              store,
              employee,
              date,
              slot,
              category,
              content,
              points: Number(points),
              paths,
              note: "",
            });
          }}
        >
          <label className="block space-y-1 text-sm">
            <span>Nhân viên</span>
            <select
              className={SELECT}
              required
              value={employee}
              onChange={(e) => setEmployee(e.target.value)}
            >
              <option value="">Chọn nhân viên</option>
              {staff.map((s) => (
                <option key={s.id} value={s.id}>
                  {s.name}
                </option>
              ))}
            </select>
          </label>
          <div className="grid grid-cols-2 gap-3">
            <label className="space-y-1 text-sm">
              <span>Ngày làm</span>
              <Input
                type="date"
                className="h-11"
                required
                min={addDays(today, -31)}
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
            <span>Nhân viên đã làm gì?</span>
            <Textarea
              required
              maxLength={1000}
              value={content}
              onChange={(e) => setContent(e.target.value)}
            />
          </label>
          <label className="block space-y-1 text-sm">
            <span>Số điểm (1–10)</span>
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
            {save.pending ? "Đang lưu…" : "Cộng điểm"}
          </Button>
        </form>
      </DialogContent>
    </Dialog>
  );
}

function InitiativeCard({ i, store }: { i: InitiativeItem; store: string }) {
  const [sure, setSure] = useState(false);
  const [again, setAgain] = useState(false);
  const revoke = useServerFn(revokeInitiative);
  const save = useInitiativeWrite((id: string) => revoke({ data: { id } }));
  return (
    <article className="space-y-1 rounded-xl border bg-card p-4 text-sm">
      <p className="flex flex-wrap items-center justify-between gap-2">
        <b className="text-base">{i.name}</b>
        <span className={`rounded-full px-2 py-0.5 text-xs font-medium ${STATE[i.status][1]}`}>
          {STATE[i.status][0]}
          {i.points !== null ? ` ${i.points} điểm` : ""}
        </span>
      </p>
      <p className="whitespace-pre-wrap">{i.content}</p>
      <p className="text-muted-foreground">
        {SLOTS[i.slot]} {dm(i.date)} · {INITIATIVE[i.category]}
        {i.task_slot ? ` (việc của ${SLOTS[i.task_slot].toLowerCase()})` : ""}
      </p>
      <p className="text-muted-foreground">
        {i.by} · {dmhm(i.at)}
        {i.revoked_at ? ` · thu hồi bởi ${i.revoked_by} ${dmhm(i.revoked_at)}` : ""}
      </p>
      {i.paths.map((p) => (
        <PrivateFile key={p} path={p} />
      ))}
      <OperationError error={save.error} />
      {i.status === "skipped" &&
        i.task_id &&
        (again ? (
          <GivePoints
            store={store}
            task={i.task_id}
            label={i.content}
            name={i.name}
            category={i.category}
          />
        ) : (
          <Button size="sm" variant="outline" className="min-h-10" onClick={() => setAgain(true)}>
            Đổi ý, cộng điểm
          </Button>
        ))}
      {i.status === "approved" && (
        <Button
          size="sm"
          variant="outline"
          className="min-h-10"
          disabled={save.pending}
          onClick={() => (sure ? save.run(i.id) : setSure(true))}
        >
          {sure ? `Bấm lần nữa để thu hồi ${i.points} điểm` : "Thu hồi điểm"}
        </Button>
      )}
    </article>
  );
}
