import { useState, type ReactNode } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { CalendarDays, ChevronLeft, ChevronRight } from "lucide-react";
import { useAuth } from "./AuthProvider";
import { LoadError } from "./LoadError";
import { BillList } from "./StockBills";
import { OperationError } from "./OperationalUI";
import { AmountFields, CARD, moveInfo, readAmount, STOCK, useStockDay } from "./StockQuick";
import { useSave } from "./useSave";
import { Button } from "./ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";
import { Input } from "./ui/input";
import { dm, dmhm, hm } from "@/lib/checklist";
import { addDays, dayLabel, shortDate } from "@/lib/schedule";
import {
  ACTIONS,
  amount,
  countCsv,
  netAmount,
  num,
  recipeText,
  type Action,
  type Change,
  type Line,
  type Move,
  type Need,
  type StockReport,
} from "@/lib/stock";
import { fixCount, fixStock, getStockReport, reopenCount } from "@/lib/stock.functions";

function useStockReport(store: string, date?: string) {
  const { access } = useAuth();
  const fetch = useServerFn(getStockReport);
  return useQuery({
    queryKey: [STOCK, access?.userId, "report", store, date ?? ""],
    queryFn: () => fetch({ data: { store, ...(date ? { date } : {}) } }),
    enabled: !!access && !!store && store !== "all",
    retry: false,
  });
}
type Fixing =
  | { kind: "move"; m: Move }
  | { kind: "line"; l: Line; count: string }
  | { kind: "reopen"; count: string }
  | null;

/** Everything written down on one day, for Quản lý and above. */
export function StockToday({
  store,
  date,
  onDate,
}: {
  store: string;
  date: string | undefined;
  onDate: (d: string) => void;
}) {
  const day = useStockDay(store, date);
  const report = useStockReport(store, date);
  const [fixing, setFixing] = useState<Fixing>(null);
  const error = day.error ?? report.error;
  if (error)
    return (
      <LoadError
        text={error.message}
        onRetry={() => {
          void day.refetch();
          void report.refetch();
        }}
      />
    );
  if (!day.data || !report.data) return <p role="status">Đang tải…</p>;
  const d = day.data;
  const r = report.data;
  const isToday = d.date === d.today;
  const empty = (["in", "make", "waste"] as const)
    .filter((a) => !d.moves.some((m) => m.action === a))
    .map((a) => ({ in: "nhập hàng", make: "đã làm", waste: "hỏng, đổ bỏ" })[a]);
  return (
    <div className="space-y-4">
      <DayNav date={d.date} today={d.today} onDate={onDate} />
      <BillList d={d} show="waiting" />
      {isToday && <Running need={r.need.filter((n) => n.why)} />}
      <div data-jump="no_count">
        <CountResult r={r} today={isToday} onFix={setFixing} onDate={onDate} />
      </div>
      {(["in", "make", "waste", "out", "last"] as Action[]).map((a) => {
        const list = d.moves.filter((m) => m.action === a);
        return (
          list.length > 0 && (
            <Block key={a} title={`${TITLES[a]} (${list.length})`}>
              {list.map((m) => (
                <Row
                  key={m.id}
                  title={m.item}
                  sub={moveInfo(m)}
                  value={a === "last" ? "" : amount(m)}
                  red={m.ordered !== null && m.qty < m.ordered}
                  onFix={() => setFixing({ kind: "move", m })}
                />
              ))}
            </Block>
          )
        );
      })}
      {empty.length > 0 && (
        <p className="px-1 text-sm text-muted-foreground">Chưa ghi gì: {empty.join(", ")}.</p>
      )}
      {d.late.length > 0 && (
        <Block title={`Ghi bù cho hôm trước (${d.late.length})`}>
          {d.late.map((m) => (
            <Row
              key={m.id}
              title={m.item}
              sub={`${ACTIONS[m.action]}, ${moveInfo(m)}`}
              value={amount(m)}
              onFix={() => setFixing({ kind: "move", m })}
            />
          ))}
        </Block>
      )}
      {r.outs.length > 0 && (
        <Block title="Ra ca đã xác nhận ghi đủ">
          {r.outs.map((o) => (
            <p key={o.id} className="border-t py-2 text-sm first-of-type:border-0">
              {o.by}, {hm(o.at)}
              {o.no_count && (
                <span className="block text-amber-800">Chưa kiểm hàng: {o.no_count}</span>
              )}
            </p>
          ))}
        </Block>
      )}
      <BillList d={d} show="done" />
      {r.changes.length > 0 && (
        <Block title="Lịch sử sửa">
          <ul className="space-y-2 text-sm">
            {r.changes.map((c) => (
              <li key={c.id}>
                {changeText(c)}
                <span className="block text-muted-foreground">
                  {c.by}, {dmhm(c.at)}
                  {c.reason && `. Lý do: ${c.reason}`}
                </span>
              </li>
            ))}
          </ul>
        </Block>
      )}
      {fixing && <FixForm f={fixing} onClose={() => setFixing(null)} />}
    </div>
  );
}
/** One day at a time with the arrows; the day in the middle opens the calendar. */
function DayNav({
  date,
  today,
  onDate,
}: {
  date: string;
  today: string;
  onDate: (d: string) => void;
}) {
  const near = date === today ? "Hôm nay" : date === addDays(today, -1) ? "Hôm qua" : "";
  return (
    <div className="flex items-center gap-2" role="group" aria-label="Xem ngày">
      <Button
        variant="outline"
        className="size-12 shrink-0 px-0"
        aria-label="Ngày trước"
        onClick={() => onDate(addDays(date, -1))}
      >
        <ChevronLeft />
      </Button>
      <label className="relative flex h-12 min-w-0 flex-1 items-center justify-center gap-2 rounded-md border bg-card focus-within:ring-2 focus-within:ring-ring">
        <CalendarDays aria-hidden className="size-4 shrink-0 text-muted-foreground" />
        <span className="truncate">
          {near && <b>{near}, </b>}
          {near ? shortDate(date) : dayLabel(date)}
        </span>
        <input
          type="date"
          aria-label="Chọn ngày"
          className="absolute inset-0 size-full cursor-pointer opacity-0"
          value={date}
          max={today}
          onClick={(e) => {
            try {
              e.currentTarget.showPicker();
            } catch {
              // Older browsers open it by themselves.
            }
          }}
          onChange={(e) => e.target.value && onDate(e.target.value)}
        />
      </label>
      <Button
        variant="outline"
        className="size-12 shrink-0 px-0"
        aria-label="Ngày sau"
        disabled={date >= today}
        onClick={() => onDate(addDays(date, 1))}
      >
        <ChevronRight />
      </Button>
      {near !== "Hôm nay" && (
        <Button variant="outline" className="h-12 shrink-0 px-3" onClick={() => onDate(today)}>
          Hôm nay
        </Button>
      )}
    </div>
  );
}
const TITLES: Record<Action, string> = {
  ...ACTIONS,
  in: "Hàng đã nhập",
  make: "Đã ủ, đã làm",
  waste: "Hàng xuất: hỏng, đổ bỏ",
  out: "Hàng xuất: chuyển sang quán kia",
};

/** Everything that is out or below its level. Only to look at: ordering stays outside the app (Owner 2026-12-25). */
function Running({ need }: { need: Need[] }) {
  if (!need.length)
    return <p className="px-1 text-sm text-muted-foreground">Không có món nào sắp hết.</p>;
  return (
    <Block title={`Sắp hết (${need.length} món)`}>
      {need.map((n) => (
        <p
          key={n.item_id}
          className="flex justify-between gap-3 border-t py-2 text-sm first-of-type:border-0"
        >
          <span className="text-base">{n.item}</span>
          <span
            className={`text-right ${n.why === "out" ? "font-medium text-red-700" : "text-muted-foreground"}`}
          >
            {why(n)}
          </span>
        </p>
      ))}
    </Block>
  );
}
const changeText = (c: Change) =>
  c.what === "count_reopen"
    ? "Cho kiểm lại từ đầu"
    : c.what === "move_undo"
      ? `Bỏ lần ghi ${c.item} ${c.old}`
      : `Sửa ${c.item} từ ${c.old} thành ${c.new}`;

function Block({ title, children }: { title: string; children: ReactNode }) {
  return (
    <section className={CARD} aria-label={title}>
      <h2 className="mb-1 font-semibold">{title}</h2>
      {children}
    </section>
  );
}
function Row({
  title,
  sub,
  value,
  red = false,
  note,
  onFix,
}: {
  title: string;
  sub: string;
  value: string;
  red?: boolean;
  note?: { text: string; off: boolean } | null;
  onFix: () => void;
}) {
  return (
    <div className="flex items-center justify-between gap-3 border-t py-2 text-sm first-of-type:border-0">
      <span className="min-w-0">
        <span className="text-base">{title}</span>
        <span className="block text-muted-foreground">{sub}</span>
        {note && (
          <span
            className={`block ${note.off ? "font-medium text-red-700" : "text-muted-foreground"}`}
          >
            {note.text}
          </span>
        )}
      </span>
      <span className="flex shrink-0 items-center gap-2">
        <b className={red ? "text-red-700" : undefined}>{value}</b>
        <Button
          variant="ghost"
          className="min-h-11 px-2 text-primary"
          aria-label={`Sửa ${title}`}
          onClick={onFix}
        >
          Sửa
        </Button>
      </span>
    </div>
  );
}
const usedText = (l: Line) => {
  if (l.total === null) return `chưa cài 1 ${l.unit} bằng bao nhiêu ${l.sub_unit ?? ""}`;
  if (l.used === null) return "";
  const span = (l.days ?? 1) > 1 ? ` trong ${l.days} ngày` : "";
  if (l.odd === "more")
    return `nhiều hơn số có thể có ${num(-l.used)} ${l.unit}, chắc quên ghi nhập hàng`;
  return [span.trim(), l.odd === "much" && `mọi khi khoảng ${num(l.usual ?? 0)}`]
    .filter(Boolean)
    .join(", ");
};

/** Used that day, from the closing count: the odd ones first, then what was used most compared with usual. */
function CountResult({
  r,
  today,
  onFix,
  onDate,
}: {
  r: StockReport;
  today: boolean;
  onFix: (f: Fixing) => void;
  onDate: (d: string) => void;
}) {
  const [all, setAll] = useState(false);
  const id = r.count_id;
  const last = r.last_count;
  if (!id)
    return (
      <Block title="Nguyên liệu đã dùng">
        <p className="text-sm text-muted-foreground">
          {today ? "Có số sau khi ca tối kiểm hàng." : "Ngày này không có kiểm hàng."}
        </p>
        {today && last && (
          <Button variant="outline" className="mt-2 min-h-11" onClick={() => onDate(last.date)}>
            Xem ngày {dm(last.date)}
          </Button>
        )}
      </Block>
    );
  // First what needs a question, then what has a recipe, then what was used.
  const rank = (l: Line) =>
    l.odd || recipeText(l)?.off ? 0 : recipeText(l) ? 1 : (l.used ?? 0) > 0 ? 2 : 3;
  const lines = [...r.lines].sort((a, b) => rank(a) - rank(b));
  const odd = r.lines.filter((l) => rank(l) === 0).length;
  const shown = all ? lines : lines.slice(0, Math.max(odd, 6));
  const download = () => {
    const url = URL.createObjectURL(new Blob([countCsv(r)], { type: "text/csv;charset=utf-8" }));
    const a = document.createElement("a");
    a.href = url;
    a.download = `kiem-hang-${r.date}.csv`;
    a.click();
    URL.revokeObjectURL(url);
  };
  return (
    <Block title="Nguyên liệu đã dùng">
      <p className="text-sm text-muted-foreground">
        Theo lần kiểm của {r.counted_by} lúc {hm(r.counted_at!)}.
        {odd > 0 && <b className="text-red-700"> {odd} món có số lạ, nên hỏi lại.</b>}
      </p>
      {shown.map((l) => (
        <Row
          key={l.item_id}
          title={l.item}
          sub={`${usedText(l) ? `${usedText(l)}, ` : ""}còn ${netAmount(l)}`}
          value={l.used !== null && l.used >= 0 ? `${num(l.used)} ${l.unit}` : ""}
          red={!!l.odd}
          note={recipeText(l)}
          onFix={() => onFix({ kind: "line", l, count: id })}
        />
      ))}
      <div className="mt-3 flex flex-wrap gap-2">
        {!all && lines.length > shown.length && (
          <Button variant="outline" className="min-h-11" onClick={() => setAll(true)}>
            Xem cả {lines.length} món
          </Button>
        )}
        <Button variant="outline" className="min-h-11" onClick={download}>
          Tải file Excel
        </Button>
        {today && (
          <Button
            variant="outline"
            className="min-h-11"
            onClick={() => onFix({ kind: "reopen", count: id })}
          >
            Cho kiểm lại
          </Button>
        )}
      </div>
    </Block>
  );
}

function FixForm({ f, onClose }: { f: NonNullable<Fixing>; onClose: () => void }) {
  const old = f.kind === "move" ? f.m : f.kind === "line" ? f.l : null;
  const text = (n: number | undefined) => (n ? num2(n) : "");
  const [qty, setQty] = useState(text(old?.qty));
  const [sub, setSub] = useState(text(old?.sub));
  const [reason, setReason] = useState("");
  const moveFn = useServerFn(fixStock);
  const lineFn = useServerFn(fixCount);
  const reopenFn = useServerFn(reopenCount);
  const value = readAmount(qty, sub);
  const save = useSave(
    async (remove: boolean) => {
      if (f.kind === "reopen") return reopenFn({ data: { count: f.count, reason } });
      if (f.kind === "move")
        return moveFn({ data: { move: f.m.id, reason, ...(remove ? {} : value) } });
      return lineFn({ data: { count: f.count, item: f.l.item_id, reason, ...value! } });
    },
    [STOCK],
    onClose,
  );
  const numbers = old && !(f.kind === "move" && f.m.action === "last");
  return (
    <Dialog open onOpenChange={(o) => !o && !save.pending && onClose()}>
      <DialogContent>
        <DialogTitle>{old ? `Sửa ${old.item}` : "Cho kiểm lại"}</DialogTitle>
        <DialogDescription>
          {old
            ? "Số cũ vẫn được giữ trong lịch sử sửa."
            : "Nhân viên kiểm lại từ đầu. Lần kiểm cũ không tính nữa."}
          {f.kind === "line" && f.l.tare > 0 && ` Gõ số cân cả vỏ (vỏ ${num(f.l.tare)}).`}
        </DialogDescription>
        <form
          className="space-y-4"
          onSubmit={(e) => {
            e.preventDefault();
            save.run(false);
          }}
        >
          {numbers && <AmountFields item={old} qty={qty} sub={sub} onQty={setQty} onSub={setSub} />}
          <label className="block space-y-1 text-sm">
            <span>Lý do</span>
            <Input
              className="h-11"
              maxLength={500}
              value={reason}
              onChange={(e) => setReason(e.target.value)}
            />
          </label>
          <OperationError error={save.error} />
          {(numbers || !old) && (
            <Button
              className="min-h-12 w-full"
              disabled={save.pending || !reason.trim() || (!!old && !value)}
            >
              {old ? "Lưu số mới" : "Cho kiểm lại"}
            </Button>
          )}
          {f.kind === "move" && (
            <Button
              type="button"
              variant="outline"
              className="min-h-12 w-full"
              disabled={save.pending || !reason.trim()}
              onClick={() => save.run(true)}
            >
              Bỏ lần ghi này
            </Button>
          )}
        </form>
      </DialogContent>
    </Dialog>
  );
}
const num2 = (n: number) => String(n).replace(".", ",");

const why = (n: Need) =>
  n.why === "out"
    ? "Đã hết"
    : n.why === "last"
      ? `${n.last_by} mở chai cuối, gói cuối ${dmhm(n.last_at!)}`
      : [
          n.left === null ? "Chưa kiểm" : `Còn ${num(n.left)} ${n.unit}`,
          n.level && `tối thiểu ${num(n.level)}`,
        ]
          .filter(Boolean)
          .join(", ");
