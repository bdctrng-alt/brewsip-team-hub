import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { ChevronDown, Trash2 } from "lucide-react";
import { listChecklists, saveTaskBoard } from "@/lib/operations.functions";
import { WEEKDAYS, type ChecklistItem, type Template } from "@/lib/operations";
import { weightLabel } from "@/lib/bonus-sheet";
import { SLOTS, itemNotes, slotKeys, slotOf, type Slot } from "@/lib/checklist";
import {
  addLines,
  boardProblem,
  changedLists,
  listOf,
  patchRow,
  removeRow,
  shared,
  toBoard,
  toggleSlot,
  type Board,
  type Row,
} from "@/lib/task-board";
import { ConfirmButton } from "./ConfirmButton";
import { useChecklistDay } from "./ChecklistDay";
import { OperationError, useOperationalWrite } from "./OperationalUI";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { Textarea } from "./ui/textarea";

const SHORT: Record<Slot, string> = { morning: "Sáng", afternoon: "Chiều", evening: "Tối" };
const draftKey = (store: string) => `brewsip-task-board:${store}`;
/** Unsaved work outlives a phone that drops the page; it ends with the tab. */
function readDraft(store: string): Board | null {
  try {
    return JSON.parse(sessionStorage.getItem(draftKey(store)) ?? "null") as Board | null;
  } catch {
    return null;
  }
}
const OPTIONS: {
  title: string;
  on: (i: ChecklistItem) => boolean;
  set: (on: boolean) => Partial<ChecklistItem>;
}[] = [
  {
    title: "Phải xong trong ca",
    on: (i) => i.transferable === false,
    set: (on) => ({ transferable: on ? false : undefined }),
  },
  {
    title: "Không cho làm trước",
    on: (i) => !!i.no_early,
    set: (on) => ({ no_early: on || undefined, open_from: undefined }),
  },
  {
    title: "Cần chụp ảnh",
    on: (i) => i.evidence_required,
    set: (on) => ({ evidence_required: on }),
  },
  {
    title: "Ưu tiên cao",
    on: (i) => i.priority === "high",
    set: (on) => ({ priority: on ? "high" : undefined }),
  },
];

/** All tasks of a store in one place: one tap for a shift, one for the level, one save for all three lists. */
export function TaskBoard({ storeId }: { storeId: string }) {
  const list = useServerFn(listChecklists);
  const q = useQuery({
    queryKey: ["v1-checklists", "in-use", storeId],
    queryFn: () => list({ data: { store: storeId } }),
    retry: false,
  });
  if (q.isPending) return <p role="status">Đang tải các việc…</p>;
  if (q.error)
    return (
      <div className="space-y-2">
        <OperationError error={q.error.message} />
        <Button variant="outline" onClick={() => void q.refetch()}>
          Thử lại
        </Button>
      </div>
    );
  const inUse = q.data.templates.filter((t) => t.is_active);
  if (!inUse.length)
    return (
      <p className="rounded-xl border p-6 text-center text-muted-foreground">
        Quán này chưa có mẫu checklist nào đang dùng. Bấm Thêm mẫu checklist để tạo mẫu cho từng ca.
      </p>
    );
  return <Rows storeId={storeId} templates={inUse} />;
}

function Rows({ storeId, templates }: { storeId: string; templates: Template[] }) {
  const [draft, setDraft] = useState(() => readDraft(storeId));
  const [openId, setOpenId] = useState<string>();
  const [text, setText] = useState("");
  const [said, setSaid] = useState("");
  const [problem, setProblem] = useState("");
  const levels = useChecklistDay(storeId).data?.report_rules?.levels;
  const board = draft ?? toBoard(templates);
  const changed = changedLists(board);
  const dirty = !!changed.length || board.rows.some((r) => !Object.keys(r.cells).length);
  const stale =
    !!draft &&
    slotKeys.some((s) => {
      const was = listOf(draft.base, s);
      const is = listOf(templates, s);
      return was?.id !== is?.id || was?.version !== is?.version;
    });
  function keep(next: Board | null) {
    setDraft(next);
    setProblem("");
    try {
      if (next) sessionStorage.setItem(draftKey(storeId), JSON.stringify(next));
      else sessionStorage.removeItem(draftKey(storeId));
    } catch {
      // Private browsing: the work is still there as long as the page is.
    }
  }
  const change = (rows: Row[]) => keep({ base: board.base, rows });
  const save = useServerFn(saveTaskBoard);
  const mutation = useOperationalWrite(
    () =>
      save({
        data: {
          store_id: storeId,
          templates: changed.map(({ id, version, items }) => ({ id, version, items })),
        },
      }),
    () => {
      keep(null);
      setSaid("");
    },
  );
  function add() {
    const r = addLines(board.rows, text);
    if (r.added) change(r.rows);
    setText("");
    setSaid(
      [
        r.added ? `Đã thêm ${r.added} việc lên đầu danh sách, giờ chọn ca cho từng việc.` : "",
        r.skipped.length ? `Đã có sẵn: ${r.skipped.join(", ")}.` : "",
      ]
        .filter(Boolean)
        .join(" "),
    );
  }
  function submit() {
    const wrong = boardProblem(board);
    if (wrong) {
      setProblem(wrong.text);
      if (wrong.id)
        document.getElementById(`task-${wrong.id}`)?.scrollIntoView?.({ block: "center" });
      return;
    }
    mutation.mutate(undefined);
  }
  return (
    <div className="space-y-4">
      <form
        className="space-y-2"
        onSubmit={(e) => {
          e.preventDefault();
          add();
        }}
      >
        <label className="block space-y-1">
          <span className="text-sm font-medium">Thêm việc (mỗi dòng một việc)</span>
          <Textarea
            rows={2}
            className="min-h-16"
            placeholder={"Bật nhạc\nThử nước dừa"}
            value={text}
            onChange={(e) => setText(e.target.value)}
          />
        </label>
        {!!text.trim() && <Button className="h-11 w-full sm:w-auto">Thêm vào danh sách</Button>}
        {said && (
          <p role="status" className="text-sm text-muted-foreground">
            {said}
          </p>
        )}
      </form>
      <p className="text-sm text-muted-foreground">
        {board.rows.length} việc. Chạm ca để xếp việc vào hoặc bỏ ra, chạm mức để đổi.
      </p>
      <ul className="divide-y overflow-hidden rounded-xl border bg-card">
        {board.rows.map((r) => (
          <TaskRow
            key={r.id}
            row={r}
            base={board.base}
            levels={levels}
            open={r.id === openId}
            onOpen={() => setOpenId(r.id === openId ? undefined : r.id)}
            onSlot={(s) => change(toggleSlot(board, r.id, s))}
            onPatch={(patch, only) => change(patchRow(board.rows, r.id, patch, only))}
            onRemove={() => change(removeRow(board, r.id))}
          />
        ))}
      </ul>
      {dirty && (
        <div className="sticky bottom-[calc(var(--bottom-bar)+0.5rem)] z-20 space-y-2 rounded-xl border bg-card p-3 shadow-lg">
          <OperationError error={problem || mutation.error} />
          {stale ? (
            <p role="alert" className="text-sm">
              Mẫu checklist đã được sửa ở chỗ khác. Bấm Bỏ thay đổi để lấy bản mới.
            </p>
          ) : (
            <p className="text-sm">
              {changed.length
                ? `Chưa lưu: ${changed.map((t) => SLOTS[slotOf(t)].toLowerCase()).join(", ")}.`
                : "Còn việc chưa chọn ca."}
            </p>
          )}
          <div className="flex gap-2">
            <ConfirmButton
              label="Bỏ thay đổi"
              title="Bỏ các thay đổi chưa lưu?"
              variant="outline"
              disabled={mutation.isPending}
              onConfirm={() => {
                keep(null);
                setSaid("");
                mutation.clearError();
              }}
            >
              <p>Danh sách trở lại như lần lưu gần nhất.</p>
            </ConfirmButton>
            <Button className="flex-1" disabled={mutation.isPending || stale} onClick={submit}>
              {mutation.isPending ? "Đang lưu…" : "Lưu"}
            </Button>
          </div>
        </div>
      )}
    </div>
  );
}

const chip = (tone: string) =>
  `min-h-10 cursor-pointer rounded-md border px-1 text-sm font-medium disabled:cursor-not-allowed disabled:opacity-40 ${
    tone || "bg-background text-muted-foreground"
  }`;
const picked = (on: boolean) => chip(on ? "border-primary bg-primary text-primary-foreground" : "");
const levelTone: Record<number, string> = {
  1: "border-slate-500 bg-slate-500 text-white",
  2: "border-sky-700 bg-sky-700 text-white",
  3: "border-amber-600 bg-amber-600 text-white",
};

function TaskRow({
  row,
  base,
  levels,
  open,
  onOpen,
  onSlot,
  onPatch,
  onRemove,
}: {
  row: Row;
  base: Template[];
  levels: number[] | null | undefined;
  open: boolean;
  onOpen: () => void;
  onSlot: (s: Slot) => void;
  onPatch: (patch: Partial<ChecklistItem>, only?: Slot) => void;
  onRemove: () => void;
}) {
  const used = slotKeys.filter((s) => row.cells[s]);
  const gone = !used.length && !!Object.keys(row.off).length;
  const weight = shared(row, (i) => i.weight ?? 2);
  const days = shared(row, (i) => i.weekdays ?? []);
  const notes = shared(row, (i) => itemNotes(i).join(" · "));
  const name = row.proto.label;
  return (
    <li id={`task-${row.id}`} className="space-y-2 p-3">
      <div className="space-y-2 md:flex md:items-center md:gap-4 md:space-y-0">
        <button
          type="button"
          aria-expanded={open}
          className="flex min-h-8 w-full min-w-0 cursor-pointer items-center gap-2 text-left md:flex-1"
          onClick={onOpen}
        >
          <span className="min-w-0 flex-1">
            <span className={`block break-words font-medium ${gone ? "line-through" : ""}`}>
              {name || "Việc chưa có tên"}
            </span>
            {gone ? (
              <span className="block text-sm text-destructive">Sẽ xóa khi bấm Lưu</span>
            ) : !used.length ? (
              <span className="block text-sm text-amber-700">Chưa chọn ca</span>
            ) : (
              notes !== "" && (
                <span className="block text-sm text-muted-foreground">
                  {notes ?? "Tùy chọn mỗi ca một khác"}
                </span>
              )
            )}
          </span>
          <ChevronDown
            aria-hidden
            className={`size-4 shrink-0 text-muted-foreground ${open ? "rotate-180" : ""}`}
          />
        </button>
        <div className="flex gap-3">
          <div
            role="group"
            aria-label={`Ca của ${name}`}
            className="grid flex-1 grid-cols-3 gap-1 md:w-44 md:flex-none"
          >
            {slotKeys.map((s) => (
              <button
                key={s}
                type="button"
                className={picked(!!row.cells[s])}
                aria-pressed={!!row.cells[s]}
                disabled={!listOf(base, s)}
                onClick={() => onSlot(s)}
              >
                {SHORT[s]}
              </button>
            ))}
          </div>
          <div
            role="group"
            aria-label={`Mức của ${name}`}
            className="grid flex-1 grid-cols-3 gap-1 md:w-44 md:flex-none"
          >
            {[1, 2, 3].map((w) => (
              <button
                key={w}
                type="button"
                className={chip((weight === w && levelTone[w]) || "")}
                aria-pressed={weight === w}
                onClick={() => onPatch({ weight: w })}
              >
                {weightLabel[w]}
              </button>
            ))}
          </div>
        </div>
      </div>
      {weight === undefined && (
        <p className="text-sm text-muted-foreground">
          Mức mỗi ca một khác (
          {used
            .map((s) => `${SHORT[s]}: ${weightLabel[row.cells[s]!.weight ?? 2]!.toLowerCase()}`)
            .join(", ")}
          ). Chạm một mức để đặt chung.
        </p>
      )}
      {open && (
        <div className="space-y-4 rounded-lg bg-muted p-3">
          <label className="block space-y-1">
            <span className="text-sm font-medium">Tên việc</span>
            <Input
              className="h-11 bg-background"
              maxLength={500}
              value={name}
              onChange={(e) => onPatch({ label: e.target.value })}
            />
          </label>
          {levels && (
            <p className="text-sm text-muted-foreground">
              Điểm trừ khi bị tính lỗi: nhẹ {levels[0]}, vừa {levels[1]}, nặng {levels[2]}.
            </p>
          )}
          {!!used.length && (
            <table className="w-full text-sm">
              <thead>
                <tr>
                  <th className="text-left font-medium">Tùy chọn</th>
                  {used.map((s) => (
                    <th key={s} className="w-14 text-center font-medium">
                      {SHORT[s]}
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {OPTIONS.map((o) => (
                  <tr key={o.title} className="border-t">
                    <td className="py-1">{o.title}</td>
                    {used.map((s) => {
                      const on = o.on(row.cells[s]!);
                      return (
                        <td key={s} className="p-0 text-center">
                          <label className="flex min-h-11 cursor-pointer items-center justify-center">
                            <input
                              type="checkbox"
                              className="size-5 accent-primary"
                              aria-label={`${o.title}, ${SLOTS[s].toLowerCase()}`}
                              checked={on}
                              onChange={(e) => onPatch(o.set(e.target.checked), s)}
                            />
                          </label>
                        </td>
                      );
                    })}
                  </tr>
                ))}
              </tbody>
            </table>
          )}
          {used
            .filter((s) => row.cells[s]!.no_early)
            .map((s) => (
              <label key={s} className="flex flex-wrap items-center gap-2 text-sm">
                <span className="min-w-0 flex-1">
                  {SLOTS[s]} được làm từ mấy giờ
                  <span className="block text-muted-foreground">
                    {s === "morning"
                      ? "Bỏ trống thì đến sớm trước giờ vào ca cũng chưa tick được."
                      : "Bỏ trống = từ đầu ca."}
                  </span>
                </span>
                <Input
                  type="time"
                  className="h-11 w-32 bg-background"
                  value={row.cells[s]!.open_from ?? ""}
                  onChange={(e) => onPatch({ open_from: e.target.value || undefined }, s)}
                />
              </label>
            ))}
          <fieldset>
            <legend className="mb-1 text-sm font-medium">
              Làm vào thứ mấy{" "}
              <span className="font-normal text-muted-foreground">
                {days === undefined
                  ? "(mỗi ca một khác, chạm để đặt chung)"
                  : days.length
                    ? "(chỉ các ngày đã chọn)"
                    : "(chưa chọn = ngày nào cũng làm)"}
              </span>
            </legend>
            <div className="grid grid-cols-7 gap-1">
              {WEEKDAYS.map(([d, t]) => {
                const on = days?.includes(d) ?? false;
                return (
                  <button
                    key={d}
                    type="button"
                    className={picked(on)}
                    aria-pressed={on}
                    onClick={() => {
                      const rest = (days ?? []).filter((x) => x !== d);
                      const next = on ? rest : [...rest, d].sort();
                      onPatch({ weekdays: next.length ? next : undefined });
                    }}
                  >
                    {t}
                  </button>
                );
              })}
            </div>
          </fieldset>
          <div className="flex items-center gap-2">
            <p className="flex-1 text-sm text-muted-foreground">
              Thứ tự, hướng dẫn, người phụ trách: sửa trong Theo từng ca.
            </p>
            {!gone && (
              <Button
                type="button"
                variant="ghost"
                className="h-11 text-destructive"
                onClick={onRemove}
              >
                <Trash2 aria-hidden /> Xóa việc
              </Button>
            )}
          </div>
        </div>
      )}
    </li>
  );
}
