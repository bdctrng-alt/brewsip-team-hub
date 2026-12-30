import { useState, type ReactNode } from "react";
import { ChevronDown } from "lucide-react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useAuth } from "./AuthProvider";
import { LoadError } from "./LoadError";
import { BillList } from "./StockBills";
import { DayNav } from "./StockDayNav";
import { OperationError } from "./OperationalUI";
import { AmountFields, moveInfo, readAmount, STOCK, useStockDay } from "./StockQuick";
import { MorningResult } from "./StockMorning";
import { CupDays, CupHandling } from "./StockCups";
import { MissedCounts } from "./StockMissed";
import { CountLeft, CountUsed } from "./StockResult";
import { useSave } from "./useSave";
import { Button } from "./ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";
import { Input } from "./ui/input";
import { dmhm, hm } from "@/lib/checklist";
import { jumpTo } from "@/lib/jump";
import {
  ACTIONS,
  amount,
  num,
  type Action,
  type Change,
  type Line,
  type MissingLine,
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
  | { kind: "line"; l: Line | MissingLine; count: string }
  | { kind: "reopen"; count: string }
  | null;

/** The rows of one day; the key also opens one from a link (?mo=in). */
type Part = Action | "left" | "used" | "low" | "cups" | "late" | "outs" | "changes";
/** The first few names, so that a closed row already says what is in it. */
const names = (list: { item: string }[]) => [...new Set(list.map((x) => x.item))].join(", ");

/**
 * One day of the store for Quản lý and above: one date on top, one row per subject with its
 * outcome, details with a tap (Owner 2026-12-29: the long page was "không hợp lý").
 */
export function StockToday({
  store,
  date,
  first,
  onDate,
}: {
  store: string;
  date: string | undefined;
  /** The row that is open at the start. */
  first?: string | undefined;
  onDate: (d: string) => void;
}) {
  const day = useStockDay(store, date);
  const report = useStockReport(store, date);
  const [fixing, setFixing] = useState<Fixing>(null);
  // Kept here, so that a row stays open while going from day to day.
  const [open, setOpen] = useState<ReadonlySet<string>>(() => new Set(first ? [first] : []));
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
  const need = r.need.filter((n) => n.why);
  const counted = r.lines.length;
  const items = counted + (r.missing?.length ?? 0);
  const fold = (id: Part) => ({
    open: open.has(id),
    onOpen: (o: boolean) =>
      setOpen((was) => {
        if (was.has(id) === o) return was;
        const next = new Set(was);
        if (o) next.add(id);
        else next.delete(id);
        return next;
      }),
  });
  const moves = (a: Action) => {
    const list = d.moves.filter((m) => m.action === a);
    const bills = a === "in" && d.bills.some((b) => b.done);
    // Rare ones only show when there is something in them.
    if (!list.length && !bills && (a === "out" || a === "last")) return null;
    return (
      <Fold
        key={a}
        title={TITLES[a]}
        sub={names(list)}
        value={
          list.length
            ? a === "in"
              ? `${new Set(list.map((m) => m.item_id)).size} món`
              : `${list.length} lần`
            : "Chưa ghi"
        }
        muted={!list.length}
        {...fold(a)}
      >
        {!list.length && <p className="text-sm text-muted-foreground">Ngày này chưa ghi gì.</p>}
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
        {bills && <BillList d={d} show="done" />}
      </Fold>
    );
  };
  return (
    <div className="space-y-4">
      <DayNav date={d.date} today={d.today} onDate={onDate} />
      <BillList d={d} show="waiting" />
      <div className="divide-y rounded-xl border bg-card">
        {isToday && (
          <Fold
            title="Sắp hết"
            sub={names(need)}
            value={need.length ? `${need.length} món` : "Không có"}
            muted={!need.length}
            alert={need.length > 0}
            {...fold("low")}
          >
            <Running need={need} />
          </Fold>
        )}
        {(["in", "make", "waste", "out", "last"] as const).map(moves)}
        <Fold
          title="Còn lại trong kho"
          sub={r.count_id ? `${r.counted_by} kiểm lúc ${hm(r.counted_at!)}` : ""}
          value={
            !r.count_id ? "Chưa kiểm" : counted < items ? `${counted}/${items} món` : `${items} món`
          }
          muted={!r.count_id}
          data-jump="no_count"
          {...fold("left")}
        >
          <CountLeft
            key={`left${d.date}`}
            r={r}
            today={isToday}
            onFix={(l, count) => setFixing({ kind: "line", l, count })}
            onReopen={(count) => setFixing({ kind: "reopen", count })}
            onDate={onDate}
          />
        </Fold>
        <Fold
          title="Nguyên liệu đã dùng"
          sub=""
          value={r.count_id ? "Xem" : "Chưa có số"}
          muted={!r.count_id}
          {...fold("used")}
        >
          <CountUsed key={`used${d.date}`} r={r} today={isToday} />
        </Fold>
        {r.morning && (r.morning.at || isToday) && (
          <Fold
            title="Cốc lẻ: sáng so với tối"
            sub=""
            value={
              !r.morning.at ? "Chưa đếm" : r.morning.lines.some((l) => l.diff) ? "Có lệch" : "Xem"
            }
            muted={!r.morning.at}
            alert={r.morning.lines.some((l) => l.diff)}
            {...fold("cups")}
          >
            <MorningResult r={r.morning} date={d.date} today={isToday} />
            <CupHandling key={`cups${d.date}`} store={store} date={d.date} />
          </Fold>
        )}
        {d.late.length > 0 && (
          <Fold
            title="Ghi bù cho hôm trước"
            sub={names(d.late)}
            value={`${d.late.length} lần`}
            {...fold("late")}
          >
            {d.late.map((m) => (
              <Row
                key={m.id}
                title={m.item}
                sub={`${ACTIONS[m.action]}, ${moveInfo(m)}`}
                value={amount(m)}
                onFix={() => setFixing({ kind: "move", m })}
              />
            ))}
          </Fold>
        )}
        {r.outs.length > 0 && (
          <Fold
            title="Ra ca đã xác nhận ghi đủ"
            sub=""
            value={`${r.outs.length} người`}
            {...fold("outs")}
          >
            {r.outs.map((o) => (
              <p key={o.id} className="border-t py-2 text-sm first-of-type:border-0">
                {o.by}, {hm(o.at)}
                {o.no_count && (
                  <span className="block text-amber-800">Chưa kiểm hàng: {o.no_count}</span>
                )}
              </p>
            ))}
          </Fold>
        )}
        {r.changes.length > 0 && (
          <Fold title="Lịch sử sửa" sub="" value={`${r.changes.length} lần`} {...fold("changes")}>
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
          </Fold>
        )}
      </div>
      <MissedCounts store={store} onDate={onDate} />
      <CupDays
        store={store}
        onDate={(x) => {
          setOpen((was) => new Set(was).add("cups"));
          onDate(x);
          jumpTo("cup_diff");
        }}
      />
      {fixing && <FixForm f={fixing} onClose={() => setFixing(null)} />}
    </div>
  );
}
const TITLES: Record<Action, string> = {
  ...ACTIONS,
  in: "Hàng đã nhập",
  make: "Đã làm",
  waste: "Hỏng, đổ bỏ",
  out: "Chuyển sang quán kia",
};

/** One row: subject on the left, outcome on the right. The cards inside lose their frame and title. */
function Fold({
  title,
  sub,
  value,
  muted = false,
  alert = false,
  "data-jump": jump,
  open,
  onOpen,
  children,
}: {
  title: string;
  sub: string;
  value: string;
  muted?: boolean;
  alert?: boolean;
  "data-jump"?: string;
  open: boolean;
  onOpen: (o: boolean) => void;
  children: ReactNode;
}) {
  return (
    <details
      className="group"
      open={open}
      data-jump={jump}
      onToggle={(e) => onOpen(e.currentTarget.open)}
    >
      <summary className="flex min-h-14 cursor-pointer list-none items-center gap-3 px-4 py-2 [&::-webkit-details-marker]:hidden">
        <span className="min-w-0 flex-1">
          <span className="block font-semibold">{title}</span>
          {sub && (
            <span className="block truncate text-sm text-muted-foreground group-open:hidden">
              {sub}
            </span>
          )}
        </span>
        <span
          className={`shrink-0 text-sm ${muted ? "text-muted-foreground" : alert ? "font-semibold text-red-700" : "font-semibold"}`}
        >
          {value}
        </span>
        <ChevronDown
          aria-hidden
          className="size-4 shrink-0 text-muted-foreground transition-transform group-open:rotate-180"
        />
      </summary>
      <div className="px-4 pb-4 [&>section]:border-0 [&>section]:p-0 [&>section]:shadow-none [&>section[data-plain]>h2]:hidden">
        {children}
      </div>
    </details>
  );
}

/** Everything that is out or below its level. Only to look at: ordering stays outside the app (Owner 2026-12-25). */
function Running({ need }: { need: Need[] }) {
  if (!need.length)
    return <p className="text-sm text-muted-foreground">Không có món nào sắp hết.</p>;
  return need.map((n) => (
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
  ));
}
const changeText = (c: Change) =>
  c.what === "count_reopen"
    ? "Cho kiểm lại từ đầu"
    : c.what === "move_undo"
      ? `Bỏ lần ghi ${c.item} ${c.old}`
      : `Sửa ${c.item} từ ${c.old} thành ${c.new}`;

function Row({
  title,
  sub,
  value,
  red = false,
  onFix,
}: {
  title: string;
  sub: string;
  value: string;
  red?: boolean;
  onFix: () => void;
}) {
  return (
    <div className="flex items-center justify-between gap-3 border-t py-2 text-sm first-of-type:border-0">
      <span className="min-w-0">
        <span className="text-base">{title}</span>
        <span className="block text-muted-foreground">{sub}</span>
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
function FixForm({ f, onClose }: { f: NonNullable<Fixing>; onClose: () => void }) {
  const old = f.kind === "move" ? f.m : f.kind === "line" ? f.l : null;
  const blank = old !== null && old.qty === undefined;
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
        <DialogTitle>{old ? `${blank ? "Điền" : "Sửa"} ${old.item}` : "Cho kiểm lại"}</DialogTitle>
        <DialogDescription>
          {blank
            ? "Món này lúc kiểm bị để trống."
            : old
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
