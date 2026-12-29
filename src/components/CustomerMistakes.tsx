import { useState } from "react";
import { useQueries, useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { SLOTS, slotKeys, type Slot } from "@/lib/checklist";
import {
  FOUND_BY,
  MISTAKES,
  mistakeEffect,
  mistakeResult,
  ownedUp,
  type FoundBy,
  type Mistake,
  type MistakeInput,
  type MistakeKind,
  type MistakesData,
} from "@/lib/customer-mistake";
import { getMistakes, removeMistake, saveMistake } from "@/lib/customer-mistake.functions";
import { formatDay } from "@/lib/employee-labels";
import { localDate, vnDateTime } from "@/lib/performance";
import { monthsOf, periodRange } from "@/lib/period";
import { addDays } from "@/lib/schedule";
import { cn } from "@/lib/utils";
import { useAuth } from "./AuthProvider";
import { ConfirmButton } from "./ConfirmButton";
import { LoadError } from "./LoadError";
import { PeriodPicker } from "./PeriodPicker";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { Label } from "./ui/label";
import { Textarea } from "./ui/textarea";
import { useSave } from "./useSave";

const SELECT = "h-11 w-full rounded-md border bg-background px-3 text-base sm:text-sm";
const KEYS = [
  "v1-mistakes",
  "v1-violations",
  "v1-violation",
  "v1-performance",
  "v1-inbox",
  "v1-bonus",
];

/** Tab "Lỗi với khách" on Vi phạm (SQL 87). Staff see and write their own; Trưởng ca and up everybody's. */
export function CustomerMistakes({
  store,
  adding,
  onClose,
  onOpen,
}: {
  store: string;
  adding: boolean;
  onClose: () => void;
  onOpen: (violation: string) => void;
}) {
  const { access } = useAuth();
  const today = localDate();
  const [range, setRange] = useState(() => periodRange("month", today));
  const { from, to } = range;
  // The server answers by month, and a week can lie in two of them.
  const months = from && to && from <= to ? monthsOf(range).slice(-12) : [];
  const fetch = useServerFn(getMistakes);
  const load = (month: string) => ({
    queryKey: ["v1-mistakes", access?.userId, store, month],
    queryFn: () => fetch({ data: { store, month } }),
    enabled: !!access && store !== "all",
    retry: false,
  });
  // The form counts this month's own reports, whatever the list shows.
  const now = useQuery(load(today.slice(0, 7)));
  const lists = useQueries({ queries: months.map(load) });
  const failed = [now, ...lists].find((q) => q.error);
  const items = lists
    .flatMap((q) => q.data?.items ?? [])
    .filter((m) => m.date >= from && m.date <= to)
    .sort((a, b) => b.date.localeCompare(a.date) || b.at.localeCompare(a.at));
  if (store === "all") return null;
  return (
    <div className="space-y-4">
      <p className="rounded-xl border border-green-300 bg-green-50 p-4 text-sm text-green-900 dark:border-green-800 dark:bg-green-950/40 dark:text-green-200">
        <b>Lỡ làm sai thì tự báo ngay:</b> vẫn được thưởng ca, và 2 lần đầu trong tháng không trừ
        điểm. Để quản lý phát hiện hoặc khách phản ánh thì bị trừ nhiều điểm hơn và mất thưởng của
        ca đó.
      </p>
      {failed?.error && (
        <LoadError text={failed.error.message} onRetry={() => void failed.refetch()} />
      )}
      {adding && now.data && (
        <MistakeForm
          key={store}
          store={store}
          data={now.data}
          month={today.slice(0, 7)}
          onClose={onClose}
          onSaved={(d) => {
            if (d < from || d > to) setRange({ from: d, to: d });
          }}
        />
      )}
      <PeriodPicker today={today} value={range} onChange={setRange} />
      {lists.some((q) => q.isPending) ? (
        <p role="status">Đang tải…</p>
      ) : (
        !failed &&
        !items.length && (
          <p className="rounded-xl border p-8 text-center text-muted-foreground">
            Thời gian này chưa ghi lỗi nào với khách.
          </p>
        )
      )}
      <div className="grid gap-3 lg:grid-cols-2">
        {items.map((m) => (
          <MistakeCard
            key={m.id}
            m={m}
            canManage={!!lists.find((q) => q.data)?.data?.can_manage}
            onOpen={onOpen}
          />
        ))}
      </div>
    </div>
  );
}

function MistakeCard({
  m,
  canManage,
  onOpen,
}: {
  m: Mistake;
  canManage: boolean;
  onOpen: (violation: string) => void;
}) {
  const remove = useServerFn(removeMistake);
  const w = useSave((id: string) => remove({ data: { id } }), KEYS);
  return (
    <article className="space-y-1 rounded-xl border bg-card p-4 text-sm">
      <div className="flex items-start justify-between gap-2">
        <h2 className="break-words text-lg font-semibold leading-snug">{m.name}</h2>
        <span
          className={cn(
            "shrink-0 rounded-full px-2.5 py-0.5 text-xs font-medium",
            m.found_by === "self" ? "bg-green-100 text-green-900" : "bg-amber-100 text-amber-900",
          )}
        >
          {FOUND_BY[m.found_by]}
        </span>
      </div>
      <p className="font-medium">{MISTAKES[m.kind]}</p>
      <p className="text-muted-foreground">
        {SLOTS[m.slot]} {formatDay(m.date)}
      </p>
      {m.note && <p className="break-words">{m.note}</p>}
      <p
        className={cn(
          "font-medium",
          m.status === "approved" && "text-red-700 dark:text-red-300",
          m.status === "pending" && "text-amber-700 dark:text-amber-300",
          (!m.status || m.status === "rejected") && "text-green-700 dark:text-green-300",
        )}
      >
        {mistakeResult(m)}
      </p>
      <p className="text-xs text-muted-foreground">
        {m.mine && m.found_by === "self" ? "Bạn báo" : `${m.by_name ?? "Quản lý"} ghi`} lúc{" "}
        {vnDateTime(m.at)}
      </p>
      {w.error && <p role="alert">{w.error}</p>}
      <div className="flex flex-wrap gap-2 pt-1">
        {m.violation_id && (
          <Button size="sm" variant="outline" onClick={() => onOpen(m.violation_id!)}>
            Xem biên bản
          </Button>
        )}
        {canManage && !m.mine && m.status !== "pending" && (
          <ConfirmButton
            size="sm"
            variant="ghost"
            label="Xóa"
            title="Xóa lỗi ghi nhầm?"
            disabled={w.pending}
            onConfirm={() => w.run(m.id)}
          >
            <p>
              {m.name}, {MISTAKES[m.kind].toLowerCase()}, {SLOTS[m.slot].toLowerCase()}{" "}
              {formatDay(m.date)}.
            </p>
            {m.status === "approved" && (
              <p>
                Bạn ấy được trả lại {m.points} điểm
                {m.found_by === "self" ? "" : " và thưởng của ca đó"}.
              </p>
            )}
          </ConfirmButton>
        )}
      </div>
    </article>
  );
}

function MistakeForm({
  store,
  data,
  month,
  onClose,
  onSaved,
}: {
  store: string;
  data: MistakesData;
  month: string;
  onClose: () => void;
  onSaved: (date: string) => void;
}) {
  const today = localDate();
  // Below Trưởng ca there is only one thing to write: one's own mistake.
  const [employee, setEmployee] = useState(data.can_report ? "" : (data.me ?? ""));
  const [found, setFound] = useState<FoundBy | "">(data.can_report ? "" : "self");
  const [date, setDate] = useState(today);
  const [slot, setSlot] = useState<Slot>(data.now_slot);
  const [kind, setKind] = useState<MistakeKind | "">("");
  const [note, setNote] = useState("");
  const own = !!employee && employee === data.me;
  const how = own ? "self" : found;
  const save = useServerFn(saveMistake);
  const w = useSave(
    (d: MistakeInput) => save({ data: d }),
    KEYS,
    () => {
      onSaved(date);
      onClose();
    },
  );
  const before =
    how && how !== "self" ? ownedUp(data.items, { employee, date, slot, kind }) : undefined;
  const people =
    data.me && !data.people.some((p) => p.id === data.me)
      ? [{ id: data.me, name: "Tôi" }, ...data.people]
      : data.people;
  if (!data.can_report && !data.me)
    return (
      <p className="rounded-xl border bg-card p-4 text-sm">
        Tài khoản của bạn chưa gắn với hồ sơ nhân viên ở cửa hàng này. Báo quản lý.
      </p>
    );
  return (
    <form
      className="max-w-xl space-y-3 rounded-xl border bg-card p-5"
      onSubmit={(e) => {
        e.preventDefault();
        if (how && kind) w.run({ store, employee, date, slot, kind, found_by: how, note });
      }}
    >
      <h2 className="font-semibold">
        {data.can_report ? "Ghi lỗi với khách" : "Tự báo lỗi của bạn"}
      </h2>
      {data.can_report && (
        <div className="space-y-1">
          <Label htmlFor="mistake-who">Ai làm sai?</Label>
          <select
            id="mistake-who"
            className={SELECT}
            required
            value={employee}
            onChange={(e) => setEmployee(e.target.value)}
          >
            <option value="">Chọn nhân viên</option>
            {people.map((p) => (
              <option key={p.id} value={p.id}>
                {p.name}
                {p.id === data.me && p.name !== "Tôi" ? " (tôi)" : ""}
              </option>
            ))}
          </select>
        </div>
      )}
      <div className="space-y-1">
        <Label htmlFor="mistake-kind">Lỗi gì?</Label>
        <select
          id="mistake-kind"
          className={SELECT}
          required
          value={kind}
          onChange={(e) => setKind(e.target.value as MistakeKind)}
        >
          <option value="">Chọn lỗi</option>
          {Object.entries(MISTAKES).map(([k, v]) => (
            <option key={k} value={k}>
              {v}
            </option>
          ))}
        </select>
      </div>
      <div className="grid grid-cols-2 gap-3">
        <div className="min-w-0 space-y-1">
          <Label htmlFor="mistake-date">Ngày</Label>
          <Input
            id="mistake-date"
            type="date"
            className="h-11 min-w-0"
            required
            max={today}
            min={own ? addDays(today, -1) : undefined}
            value={date}
            onChange={(e) => setDate(e.target.value)}
          />
        </div>
        <div className="min-w-0 space-y-1">
          <Label htmlFor="mistake-slot">Ca</Label>
          <select
            id="mistake-slot"
            className={SELECT}
            value={slot}
            onChange={(e) => setSlot(e.target.value as Slot)}
          >
            {slotKeys.map((s) => (
              <option key={s} value={s}>
                {SLOTS[s]}
              </option>
            ))}
          </select>
        </div>
      </div>
      {data.can_report && !own && (
        <fieldset className="space-y-2">
          <legend className="mb-1 text-sm font-medium">Vì sao biết?</legend>
          {(Object.keys(FOUND_BY) as FoundBy[]).map((f) => (
            <label
              key={f}
              className={cn(
                "flex cursor-pointer items-start gap-3 rounded-lg border p-3 text-sm",
                found === f && "border-primary ring-1 ring-primary",
              )}
            >
              <input
                type="radio"
                name="found"
                className="mt-1"
                required
                checked={found === f}
                onChange={() => setFound(f)}
              />
              <span>
                <b>{f === "self" ? "Bạn ấy tự báo" : FOUND_BY[f]}</b>
                {f === "customer" && " hoặc đánh giá thấp"}
                <span className="block text-muted-foreground">{mistakeEffect(f, data)}</span>
              </span>
            </label>
          ))}
        </fieldset>
      )}
      {own && (
        <p className="rounded-lg bg-muted p-3 text-sm font-medium">
          {mistakeEffect("self", data, date.slice(0, 7) === month ? data.my_self : undefined)}
        </p>
      )}
      {before && (
        <p
          role="alert"
          className="rounded-lg border border-amber-300 bg-amber-50 p-3 text-sm text-amber-950"
        >
          {before.name} đã tự báo lỗi này lúc {vnDateTime(before.at)}. Nếu là cùng một lỗi thì đừng
          ghi thêm.
        </p>
      )}
      <div className="space-y-1">
        <Label htmlFor="mistake-note">Kể ngắn gọn (không bắt buộc)</Label>
        <Textarea
          id="mistake-note"
          value={note}
          maxLength={1000}
          placeholder="Ví dụ: trà sữa thiếu trân châu, đã làm lại cho khách"
          onChange={(e) => setNote(e.target.value)}
        />
      </div>
      {w.error && <p role="alert">{w.error}</p>}
      <div className="flex gap-2">
        <Button disabled={w.pending}>{own || !data.can_report ? "Gửi" : "Lưu"}</Button>
        <Button type="button" variant="ghost" onClick={onClose}>
          Đóng
        </Button>
      </div>
    </form>
  );
}
