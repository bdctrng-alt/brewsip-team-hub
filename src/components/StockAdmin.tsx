import { useState, type ReactNode } from "react";
import { ChevronLeft, ChevronRight } from "lucide-react";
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
import { StockIn } from "./StockIn";
import { MissedCounts } from "./StockMissed";
import { CountLeft, CountUsed, usedLines } from "./StockResult";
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

/** What one day is made of. One part is on screen at a time (?mo=in), so each is easy to read. */
type Part = Action | "left" | "used" | "low" | "cups" | "late" | "outs" | "changes";
/** The first few names, so that a tile already says what is in it. */
const names = (list: { item: string }[]) => [...new Set(list.map((x) => x.item))].join(", ");

type Block = {
  id: Part;
  title: string;
  value: string;
  sub?: string;
  /** Nothing there yet. */
  muted?: boolean;
  alert?: boolean;
  jump?: string;
  body: ReactNode;
};

/**
 * One day of the store for Quản lý and above. First a board of tiles, grouped by what they answer;
 * a tap opens that one part in place of the board and "Quay lại" returns to it. The folded rows
 * before this were all one weight and mixed open lists with closed ones (Owner 2026-12-31: "rất
 * rối mắt"). The arrows of the day stay on top, so one part can be followed from day to day.
 */
export function StockToday({
  store,
  date,
  part,
  onDate,
  onPart,
}: {
  store: string;
  date: string | undefined;
  /** The part on screen; none = the board. */
  part?: string | undefined;
  /** Another day, with the same part unless told otherwise. */
  onDate: (d: string, part?: string) => void;
  onPart: (part: string | undefined) => void;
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
  const back = (
    <Button
      variant="ghost"
      className="-ml-2 min-h-11 gap-1 px-2 text-primary"
      onClick={() => onPart(undefined)}
    >
      <ChevronLeft aria-hidden /> Quay lại Xem kho
    </Button>
  );
  if (part === IN_PERIOD)
    return (
      <div className="space-y-2">
        {back}
        <StockIn key={store} store={store} today={d.today} onDate={(x) => onDate(x, "in")} />
      </div>
    );
  const isToday = d.date === d.today;
  const need = r.need.filter((n) => n.why);
  const blank = r.missing?.length ?? 0;
  const used = usedLines(r).length;
  const cupsOff = !!r.morning?.lines.some((l) => l.diff);

  const moves = (a: Action): Block | null => {
    const list = d.moves.filter((m) => m.action === a);
    const bills = a === "in" && d.bills.some((b) => b.done);
    // Rare ones only show when there is something in them, or when a link opens them.
    if (!list.length && !bills && (a === "out" || a === "last") && part !== a) return null;
    return {
      id: a,
      title: TITLES[a],
      sub: names(list),
      value: list.length
        ? a === "in"
          ? `${new Set(list.map((m) => m.item_id)).size} món`
          : `${list.length} lần`
        : "Chưa ghi",
      muted: !list.length,
      body: (
        <>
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
          {a === "in" && (
            <Button
              variant="outline"
              className="mt-3 h-11 w-full"
              onClick={() => onPart(IN_PERIOD)}
            >
              Xem theo tuần, theo tháng
            </Button>
          )}
        </>
      ),
    };
  };
  const some = (list: (Block | null | false | undefined)[]) => list.filter((x): x is Block => !!x);

  const written = some((["in", "make", "waste", "out", "last"] as const).map(moves));
  const counted = some([
    isToday && {
      id: "low",
      title: "Sắp hết",
      sub: names(need),
      value: need.length ? `${need.length} món` : "Không có",
      muted: !need.length,
      alert: need.length > 0,
      body: <Running need={need} />,
    },
    {
      id: "left",
      title: "Còn lại trong kho",
      sub: !r.count_id
        ? ""
        : blank
          ? `${blank} món chưa kiểm`
          : `${r.counted_by} kiểm lúc ${hm(r.counted_at!)}`,
      value: r.count_id ? `${r.lines.length} món` : "Chưa kiểm",
      muted: !r.count_id,
      jump: "no_count",
      body: (
        <CountLeft
          key={`left${d.date}`}
          r={r}
          today={isToday}
          onFix={(l, count) => setFixing({ kind: "line", l, count })}
          onReopen={(count) => setFixing({ kind: "reopen", count })}
          onDate={onDate}
        />
      ),
    },
    {
      id: "used",
      title: "Nguyên liệu đã dùng",
      sub: used ? "Từ lần kiểm trước" : "",
      value: !r.count_id ? "Chưa có số" : used ? `${used} món` : "Xem",
      muted: !r.count_id,
      body: <CountUsed key={`used${d.date}`} r={r} today={isToday} />,
    },
    !!r.morning &&
      (!!r.morning.at || isToday || part === "cups") && {
        id: "cups",
        title: "Cốc lẻ: sáng so với tối",
        value: !r.morning.at ? "Chưa đếm" : cupsOff ? "Có lệch" : "Xem",
        muted: !r.morning.at,
        alert: cupsOff,
        // Inside, the comparison itself carries the mark.
        jump: "cup_diff",
        body: (
          <>
            <MorningResult r={r.morning} date={d.date} today={isToday} />
            <CupHandling key={`cups${d.date}`} store={store} date={d.date} />
          </>
        ),
      },
  ]);
  const extra = some([
    d.late.length > 0 && {
      id: "late",
      title: "Ghi bù cho hôm trước",
      sub: names(d.late),
      value: `${d.late.length} lần`,
      body: d.late.map((m) => (
        <Row
          key={m.id}
          title={m.item}
          sub={`${ACTIONS[m.action]}, ${moveInfo(m)}`}
          value={amount(m)}
          onFix={() => setFixing({ kind: "move", m })}
        />
      )),
    },
    r.outs.length > 0 && {
      id: "outs",
      title: "Ra ca đã xác nhận ghi đủ",
      value: `${r.outs.length} người`,
      body: r.outs.map((o) => (
        <p key={o.id} className="border-t py-2 text-sm first-of-type:border-0">
          {o.by}, {hm(o.at)}
          {o.no_count && <span className="block text-amber-800">Chưa kiểm hàng: {o.no_count}</span>}
        </p>
      )),
    },
    r.changes.length > 0 && {
      id: "changes",
      title: "Lịch sử sửa",
      value: `${r.changes.length} lần`,
      body: (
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
      ),
    },
  ]);
  const shown = [...written, ...counted, ...extra].find((b) => b.id === part);
  return (
    <div className="space-y-4">
      <DayNav date={d.date} today={d.today} onDate={(x) => onDate(x, part)} />
      {part ? (
        <section aria-label={shown?.title ?? "Mục đang xem"} className="space-y-2">
          {back}
          <div
            className="rounded-xl border bg-card p-4"
            data-jump={shown?.jump === "no_count" ? "no_count" : undefined}
          >
            {shown ? (
              <>
                <div className="mb-3 flex items-baseline justify-between gap-3 border-b pb-3">
                  <h2 className="text-lg font-semibold">{shown.title}</h2>
                  <span className={`shrink-0 text-sm ${toneOf(shown)}`}>{shown.value}</span>
                </div>
                <div className="[&>section]:border-0 [&>section]:p-0 [&>section]:shadow-none [&>section[data-plain]>h2]:hidden">
                  {shown.body}
                </div>
              </>
            ) : (
              <p className="text-sm text-muted-foreground">Ngày này không có gì ở mục này.</p>
            )}
          </div>
        </section>
      ) : (
        <>
          <BillList d={d} show="waiting" />
          {/* First: "Sắp hết" is what has to be ordered. */}
          <Group title="Kiểm hàng">
            <Tiles list={counted} onPart={onPart} />
          </Group>
          <Group title="Ghi trong ngày">
            <Tiles list={written} onPart={onPart} />
          </Group>
          <Group title="Xem lại">
            <button
              type="button"
              className="flex min-h-14 w-full items-center gap-3 rounded-xl border bg-card px-4 py-2 text-left hover:bg-accent"
              onClick={() => onPart(IN_PERIOD)}
            >
              <span className="min-w-0 flex-1">Hàng nhập theo tuần, theo tháng</span>
              <ChevronRight aria-hidden className="size-4 shrink-0 text-muted-foreground" />
            </button>
            {extra.length > 0 && (
              <ul className="divide-y rounded-xl border bg-card">
                {extra.map((b) => (
                  <li key={b.id}>
                    <button
                      type="button"
                      className="flex min-h-12 w-full items-center gap-3 px-4 py-2 text-left hover:bg-accent"
                      onClick={() => onPart(b.id)}
                    >
                      <span className="min-w-0 flex-1">{b.title}</span>
                      <span className="shrink-0 text-sm text-muted-foreground">{b.value}</span>
                      <ChevronRight aria-hidden className="size-4 shrink-0 text-muted-foreground" />
                    </button>
                  </li>
                ))}
              </ul>
            )}
            <MissedCounts store={store} onDate={onDate} />
            <CupDays
              store={store}
              onDate={(x) => {
                onDate(x, "cups");
                jumpTo("cup_diff");
              }}
            />
          </Group>
        </>
      )}
      {fixing && <FixForm f={fixing} onClose={() => setFixing(null)} />}
    </div>
  );
}
/** The part that is about many days, so the arrows of the day are not on it. */
const IN_PERIOD = "nhap-ky";
const toneOf = (b: Block) =>
  b.muted
    ? "text-muted-foreground"
    : b.alert
      ? "font-semibold text-red-700"
      : "font-semibold text-foreground";

function Group({ title, children }: { title: string; children: ReactNode }) {
  return (
    <section aria-label={title} className="space-y-2">
      <h2 className="text-sm font-semibold text-muted-foreground">{title}</h2>
      {children}
    </section>
  );
}

function Tiles({ list, onPart }: { list: Block[]; onPart: (id: string) => void }) {
  return (
    <div className="grid grid-cols-2 gap-2 sm:grid-cols-3">
      {list.map((b) => (
        <button
          key={b.id}
          type="button"
          data-jump={b.jump}
          className={`flex min-h-24 min-w-0 flex-col rounded-xl border p-3 text-left hover:border-primary/50 focus-visible:outline-2 ${b.alert ? "border-red-300 bg-red-50" : "bg-card"}`}
          onClick={() => onPart(b.id)}
        >
          <span className="text-sm">{b.title}</span>
          <span className={`mt-auto pt-1 ${b.muted ? "text-base" : "text-xl"} ${toneOf(b)}`}>
            {b.value}
          </span>
          {b.sub && (
            <span className="block w-full truncate text-xs text-muted-foreground">{b.sub}</span>
          )}
        </button>
      ))}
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
