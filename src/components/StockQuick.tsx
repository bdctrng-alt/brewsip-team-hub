import { useRef, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useAuth } from "./AuthProvider";
import { BillList, BillPhoto, BillsSent } from "./StockBills";
import { OperationError } from "./OperationalUI";
import { useSave } from "./useSave";
import { Button } from "./ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";
import { Input } from "./ui/input";
import { dmhm, hm } from "@/lib/checklist";
import {
  ACTIONS,
  amount,
  backText,
  logText,
  num,
  parseQty,
  PICKS,
  plain,
  WASTE,
  type Back,
  type Item,
  type LogInput,
  type Move,
  type StockDay,
  type Waste,
} from "@/lib/stock";
import { finishBatch, fixStock, getStockDay, logStock } from "@/lib/stock.functions";

export const STOCK = "v1-stock";
export const CARD = "rounded-xl border bg-card p-4";
export const FIELD = "h-11 w-full rounded-md border bg-background px-3";

export function useStockDay(store: string, date?: string) {
  const { access } = useAuth();
  const fetch = useServerFn(getStockDay);
  return useQuery({
    queryKey: [STOCK, access?.userId, "day", store, date ?? ""],
    queryFn: () => fetch({ data: { store, ...(date ? { date } : {}) } }),
    enabled: !!access && !!store && store !== "all",
    // Colleagues write on their own phones.
    refetchInterval: 60_000,
    retry: false,
  });
}

const WRITING = "Đang ghi…";
/** Takes back one's own entry of the last 10 minutes. */
function useUndo() {
  const fn = useServerFn(fixStock);
  return useSave(
    (d: { move: string; name: string }) => fn({ data: { move: d.move, reason: "" } }),
    [STOCK],
    undefined,
    { doing: "Đang bỏ…", done: (d) => `Đã bỏ lần ghi ${d.name}` },
  );
}
type Entry = Omit<LogInput, "id" | "store" | "item"> & { item: Item };
/** The same entry sent again after a lost connection keeps its id, so it is written once. */
function useLog(store: string, onDone?: () => void) {
  const fn = useServerFn(logStock);
  const undo = useUndo();
  const last = useRef<{ key: string; id: string } | null>(null);
  const written = useRef("");
  return useSave(
    async ({ item, ...rest }: Entry) => {
      const d = { ...rest, item: item.id };
      const key = JSON.stringify(d);
      if (last.current?.key !== key) last.current = { key, id: crypto.randomUUID() };
      written.current = last.current.id;
      await fn({ data: { ...d, store, id: last.current.id } });
      last.current = null;
    },
    [STOCK],
    onDone,
    {
      doing: WRITING,
      done: (d) => logText(d.item, d),
      undo: (d) => {
        const move = written.current;
        // Goods without a bill are typed one after another in a window that stays open.
        return d.action === "in" ? undefined : () => undo.run({ move, name: d.item.name });
      },
    },
  );
}

type Open =
  { kind: "in"; typing?: boolean } | { kind: "waste" | "out"; item?: Item; batch?: string } | null;

/** The three tabs in which the shift writes something down. */
export type Part = "in" | "make" | "out";
export function StockQuick({
  store,
  d,
  part,
  late = false,
  compact = false,
  onDays,
}: {
  store: string;
  d: StockDay;
  part: Part;
  /** Opens with "Ghi bù" switched on. */
  late?: boolean;
  /** Only the buttons, small: for the Ra ca page. */
  compact?: boolean;
  /** Goes to the goods of earlier days; only Quản lý and above can see them. */
  onDays?: () => void;
}) {
  // null = it is happening now. Goes back to now after every entry, so nobody stays in the past by mistake.
  const [back, setBack] = useState<Back | null>(late ? NOW : null);
  const log = useLog(store, () => setBack(null));
  const doneFn = useServerFn(finishBatch);
  const finish = useSave((m: Move) => doneFn({ data: { id: m.id } }), [STOCK], undefined, {
    doing: WRITING,
    done: (m) => `Đã ghi dùng hết ${m.item}`,
  });
  const [open, setOpen] = useState<Open>(null);
  const [typing, setTyping] = useState<Item | null>(null);
  const made = d.items.filter((i) => i.kind === "made" && i.is_active);
  const came = d.moves.filter((m) => m.action === "in");
  const gone = d.moves.filter((m) => m.action === "waste" || m.action === "out");
  const off = d.must_punch || log.pending || (!!back && !back.time);
  const when = back ? { back } : {};
  const close = () => {
    setOpen(null);
    setTyping(null);
    setBack(null);
  };
  const seesBills = d.can_manage || (d.can_take_bills && !d.must_punch);
  // The waiting ones, also of earlier days, stand in their own card above.
  const bills = seesBills ? d.bills.filter((b) => b.done) : d.bills;
  const make = (i: Item, qty: number) => log.run({ item: i, action: "make", qty, ...when });
  return (
    <div className={compact ? "space-y-3" : "space-y-5"}>
      {d.must_punch && (
        <p role="note" className="rounded-xl border border-amber-300 bg-amber-50 p-4 text-sm">
          Quét QR ở quầy và bấm <b>Vào ca</b> trước, rồi mới ghi được.
        </p>
      )}
      {part === "make" && !compact && d.expiring.length > 0 && (
        <Expiring
          moves={d.expiring}
          disabled={d.must_punch || finish.pending}
          onFinished={finish.run}
          onWaste={(m) => {
            const item = d.items.find((i) => i.id === m.item_id);
            setOpen({ kind: "waste", ...(item ? { item } : {}), batch: m.id });
          }}
        />
      )}
      <OperationError error={log.error || finish.error} />
      {part === "make" && !compact && made.length > 0 && <MadeToday items={made} moves={d.moves} />}
      <LateBar
        back={back}
        onChange={setBack}
        disabled={d.must_punch}
        text={compact ? "Từ lúc trước rồi? Chọn giờ" : "Quên ghi? Bấm để ghi bù"}
      />
      {part === "in" && (
        <section aria-label="Nhập hàng" className="space-y-3">
          <BigButton
            title={compact ? "Chụp bill" : "Chụp bill nhập hàng"}
            sub={compact ? "" : "không có bill thì gõ món"}
            small={compact}
            disabled={off}
            onClick={() => setOpen({ kind: "in" })}
          />
          {compact && (
            <BigButton
              title="Không có bill, gõ món"
              small
              disabled={off}
              onClick={() => setOpen({ kind: "in", typing: true })}
            />
          )}
          {!compact && (
            <>
              {seesBills && <BillList d={d} show="waiting" />}
              <h2 className="font-semibold">Hôm nay đã nhập</h2>
              <BillsSent bills={bills} />
              {(came.length > 0 || !bills.length) && <MoveList moves={came} />}
              <LateList moves={d.late.filter((m) => m.action === "in")} />
              {onDays && (
                <Button variant="outline" className="h-12 w-full" onClick={onDays}>
                  Xem hàng nhập các ngày trước
                </Button>
              )}
            </>
          )}
        </section>
      )}
      {part === "make" && (
        <section aria-label="Nguyên liệu đã làm">
          {!compact && <h2 className="mb-2 font-semibold">Nguyên liệu đã làm: làm xong thì bấm</h2>}
          <div className="grid grid-cols-2 gap-3">
            {made.map((i) =>
              i.tap === "pick" ? (
                <div key={i.id} className={`${CARD} col-span-2`}>
                  <p className="mb-2 flex justify-between">
                    <b className="text-lg">{i.name}</b>
                    <span className="text-sm text-muted-foreground">mấy {i.batch_unit}?</span>
                  </p>
                  <div className="grid grid-cols-6 gap-2">
                    {(i.picks ?? PICKS).map((n) => (
                      <Button
                        key={n}
                        variant="outline"
                        className="h-12 px-0 text-lg"
                        aria-label={`${i.name} ${n} ${i.batch_unit}`}
                        disabled={off}
                        onClick={() => make(i, n)}
                      >
                        {num(n)}
                      </Button>
                    ))}
                  </div>
                  <Button
                    variant="ghost"
                    className="mt-2 min-h-11 w-full text-primary"
                    aria-label={`${i.name} số khác`}
                    disabled={off}
                    onClick={() => setTyping(i)}
                  >
                    Số khác
                  </Button>
                </div>
              ) : (
                <BigButton
                  key={i.id}
                  title={i.name}
                  small={compact}
                  sub={i.tap === "one" ? `1 ${i.batch_unit}` : `gõ số ${i.batch_unit}`}
                  disabled={off}
                  onClick={() => (i.tap === "one" ? make(i, 1) : setTyping(i))}
                />
              ),
            )}
          </div>
          {!made.length && (
            <p className={`${CARD} text-sm text-muted-foreground`}>
              Chưa có món tự làm nào. Quản lý thêm ở mục Danh sách món.
            </p>
          )}
          {!compact && <LateList moves={d.late.filter((m) => m.action === "make")} />}
        </section>
      )}
      {part === "out" && (
        <section aria-label="Xuất hàng" className="space-y-3">
          <div className="grid grid-cols-2 gap-3">
            <BigButton
              title="Hỏng, đổ bỏ"
              sub="hết hạn, làm sai"
              small={compact}
              disabled={off}
              onClick={() => setOpen({ kind: "waste" })}
            />
            <BigButton
              title="Chuyển quán"
              sub="đưa sang quán kia"
              small={compact}
              disabled={off}
              onClick={() => setOpen({ kind: "out" })}
            />
          </div>
          <p className="text-xs text-muted-foreground">
            Nguyên liệu lấy ra pha hằng ngày thì không phải ghi.
          </p>
          {!compact && <MoveList moves={gone} />}
          {!compact && (
            <LateList moves={d.late.filter((m) => m.action === "waste" || m.action === "out")} />
          )}
        </section>
      )}
      {typing && <TypeAmount store={store} item={typing} action="make" {...when} onClose={close} />}
      {open?.kind === "in" && (
        <Arrivals store={store} d={d} typed={!!open.typing} {...when} onClose={close} />
      )}
      {(open?.kind === "waste" || open?.kind === "out") && (
        <GoneForm
          store={store}
          d={d}
          kind={open.kind}
          first={open.item}
          batch={open.batch}
          {...when}
          onClose={close}
        />
      )}
    </div>
  );
}

const NOW: Back = { days: 0, time: "" };
/** Forgot to write something down? Say when it was, then use the same buttons. */
function LateBar({
  back,
  onChange,
  disabled,
  text,
}: {
  back: Back | null;
  onChange: (b: Back | null) => void;
  disabled: boolean;
  text: string;
}) {
  if (!back)
    return (
      <Button
        variant="ghost"
        className="-my-2 min-h-11 px-0 text-primary"
        disabled={disabled}
        onClick={() => onChange(NOW)}
      >
        {text}
      </Button>
    );
  return (
    <section
      aria-label="Ghi bù"
      className="space-y-3 rounded-xl border border-amber-300 bg-amber-50 p-4"
    >
      <p className="flex items-center justify-between gap-3 font-semibold">
        Ghi bù: làm lúc nào?
        <Button variant="ghost" className="-my-2 min-h-11" onClick={() => onChange(null)}>
          Bỏ
        </Button>
      </p>
      <div className="grid grid-cols-3 gap-2">
        {([1, 0] as const).map((days) => (
          <Button
            key={days}
            variant={back.days === days ? "default" : "outline"}
            className="h-11 px-0"
            aria-pressed={back.days === days}
            onClick={() => onChange({ ...back, days })}
          >
            {days ? "Hôm qua" : "Hôm nay"}
          </Button>
        ))}
        <Input
          type="time"
          aria-label="Giờ"
          className="h-11 bg-background"
          value={back.time}
          onChange={(e) => onChange({ ...back, time: e.target.value })}
        />
      </div>
      <p className="text-sm">
        {back.time ? "Giờ bấm món ở dưới như thường." : "Chọn giờ, nhớ khoảng nào cũng được."}
      </p>
    </section>
  );
}
function LateList({ moves }: { moves: Move[] }) {
  if (!moves.length) return null;
  return (
    <div>
      <h2 className="mt-4 mb-2 font-semibold">Ghi bù cho hôm qua</h2>
      <MoveList moves={moves} />
    </div>
  );
}

/**
 * What the next shift asks first: is the phin brewed, is the kem made? One short line per item;
 * who made it and the batch before open with a tap. Only batches, never what is left.
 */
function MadeToday({ items, moves }: { items: Item[]; moves: Move[] }) {
  const undo = useUndo();
  return (
    <section aria-label="Hôm nay đã làm">
      <h2 className="text-sm text-muted-foreground">Hôm nay đã làm</h2>
      <OperationError error={undo.error} />
      <ul className="divide-y text-sm">
        {items.map((i) => {
          const today = moves.filter((m) => m.item_id === i.id && m.action === "make");
          const old = i.last_make;
          return (
            <li key={i.id}>
              <details>
                <summary className="flex min-h-9 cursor-pointer list-none items-center justify-between gap-3 [&::-webkit-details-marker]:hidden">
                  <span>{i.name}</span>
                  {today[0] ? (
                    <span className="font-medium text-green-800">
                      {num(today.reduce((n, m) => n + m.qty, 0))} {i.batch_unit} · {hm(today[0].at)}
                    </span>
                  ) : (
                    <span className="font-medium text-amber-800">Chưa làm</span>
                  )}
                </summary>
                <div className="space-y-1 pb-2 text-muted-foreground">
                  {today.map((m) => (
                    <p key={m.id} className="flex items-center justify-between gap-3">
                      <span>
                        {amount(m)}, {moveInfo(m)}
                      </span>
                      {m.can_undo && (
                        <Button
                          variant="outline"
                          className="min-h-11 shrink-0 text-foreground"
                          aria-label={`Hoàn tác ${m.item}`}
                          disabled={undo.pending}
                          onClick={() => undo.run({ move: m.id, name: m.item })}
                        >
                          Hoàn tác
                        </Button>
                      )}
                    </p>
                  ))}
                  {!today.length && (
                    <p>
                      {old
                        ? `Gần nhất ${dmhm(old.at)}, ${amount(old)}, ${old.by}${old.finished ? ", đã dùng hết" : ""}`
                        : "Chưa ghi lần nào."}
                    </p>
                  )}
                </div>
              </details>
            </li>
          );
        })}
      </ul>
      <p className="mt-1 text-xs text-muted-foreground">
        Bấm vào món để xem ai làm, hoặc bỏ lần vừa ghi nhầm.
      </p>
    </section>
  );
}

function BigButton({
  title,
  sub = "",
  small = false,
  disabled,
  onClick,
}: {
  title: string;
  sub?: string;
  small?: boolean;
  disabled: boolean;
  onClick: () => void;
}) {
  return (
    <button
      type="button"
      className={`flex w-full items-center border bg-card hover:bg-muted active:bg-muted disabled:opacity-50 ${small ? "min-h-14 gap-2 rounded-xl px-2.5 py-2 text-left" : "min-h-20 flex-col justify-center gap-1 rounded-2xl p-3 text-center"}`}
      disabled={disabled}
      onClick={onClick}
    >
      <span className="min-w-0">
        <span className={`block leading-tight font-semibold ${small ? "" : "text-lg"}`}>
          {title}
        </span>
        {sub && <span className="text-sm text-muted-foreground">{sub}</span>}
      </span>
    </button>
  );
}

/** Batches past or near their time, one line each: a card per batch pushed the buttons off the screen. */
function Expiring({
  moves,
  disabled,
  onFinished,
  onWaste,
}: {
  moves: Move[];
  disabled: boolean;
  onFinished: (m: Move) => void;
  onWaste: (m: Move) => void;
}) {
  const now = new Date().toISOString();
  return (
    <section
      aria-label="Hết hạn, sắp hết hạn"
      className="rounded-xl border border-amber-300 bg-amber-50 px-4 py-3 text-sm"
    >
      <h2 className="font-semibold">Mẻ hết hạn, sắp hết hạn ({moves.length})</h2>
      <ul className="divide-y divide-amber-200">
        {moves.map((m) => {
          const over = m.expires_at! < now;
          return (
            <li key={m.id} className="flex items-center justify-between gap-2 py-2">
              <span className="min-w-0">
                <span className="block text-base">{m.item}</span>
                <span className={over ? "text-red-700" : "text-muted-foreground"}>
                  {over ? "Hết hạn" : "Dùng đến"} {dmhm(m.expires_at!)}
                </span>
              </span>
              <span className="flex shrink-0 gap-1.5">
                <Button
                  variant="outline"
                  className="h-11 px-2.5"
                  aria-label={`${m.item} đã dùng hết`}
                  disabled={disabled}
                  onClick={() => onFinished(m)}
                >
                  Dùng hết
                </Button>
                <Button
                  variant="outline"
                  className="h-11 px-2.5"
                  aria-label={`Đổ bỏ ${m.item}`}
                  disabled={disabled}
                  onClick={() => onWaste(m)}
                >
                  Đổ bỏ
                </Button>
              </span>
            </li>
          );
        })}
      </ul>
    </section>
  );
}

/** One entry as a sentence: "PA, 14:20, dùng đến 28/12 14:20". */
export function moveInfo(m: Move) {
  return [
    `${m.by}, ${m.entered_at ? `${dmhm(m.at)}, ghi bù lúc ${dmhm(m.entered_at)}` : hm(m.at)}`,
    m.ordered !== null && m.ordered !== m.qty && `đặt ${num(m.ordered)}`,
    m.expires_at && `dùng đến ${dmhm(m.expires_at)}`,
    m.by_bill && "theo bill",
    m.reason && WASTE[m.reason].toLowerCase(),
    m.note,
  ]
    .filter(Boolean)
    .join(", ");
}

function MoveList({ moves }: { moves: Move[] }) {
  const undo = useUndo();
  if (!moves.length)
    return (
      <p className={`${CARD} text-sm text-muted-foreground`}>Hôm nay chưa ghi gì ở mục này.</p>
    );
  return (
    <>
      <OperationError error={undo.error} />
      <ul className="divide-y rounded-xl border bg-card px-4">
        {moves.map((m) => (
          <li key={m.id} className="flex items-center justify-between gap-3 py-3 text-sm">
            <span className="min-w-0">
              <b className="text-base">
                {m.item}
                {m.action !== "last" && `: ${amount(m)}`}
              </b>
              <span className="block text-muted-foreground">
                {ACTIONS[m.action]} · {moveInfo(m)}
              </span>
            </span>
            {m.can_undo && (
              <Button
                variant="outline"
                className="min-h-11 shrink-0"
                aria-label={`Hoàn tác ${m.item}`}
                disabled={undo.pending}
                onClick={() => undo.run({ move: m.id, name: m.item })}
              >
                Hoàn tác
              </Button>
            )}
          </li>
        ))}
      </ul>
      {moves.some((m) => m.can_undo) && (
        <p className="mt-2 text-xs text-muted-foreground">
          Ghi nhầm thì bấm Hoàn tác trong 10 phút. Sau đó nhờ quản lý sửa.
        </p>
      )}
    </>
  );
}

/** "4 gói" and, where the item is opened and weighed, "+ 120 g". */
export function AmountFields({
  item,
  qty,
  sub,
  onQty,
  onSub,
}: {
  item: Pick<Item, "unit" | "sub_unit">;
  qty: string;
  sub: string;
  onQty: (v: string) => void;
  onSub: (v: string) => void;
}) {
  return (
    <div className="grid grid-cols-2 gap-3">
      <label className="space-y-1 text-sm">
        <span>Số {item.unit}</span>
        <Input
          inputMode="decimal"
          className="h-12 text-lg"
          value={qty}
          onChange={(e) => onQty(e.target.value)}
        />
      </label>
      {item.sub_unit && (
        <label className="space-y-1 text-sm">
          <span>Lẻ ({item.sub_unit})</span>
          <Input
            inputMode="decimal"
            className="h-12 text-lg"
            value={sub}
            onChange={(e) => onSub(e.target.value)}
          />
        </label>
      )}
    </div>
  );
}
/** undefined = something typed is not a number, or nothing is typed. */
export function readAmount(qty: string, sub: string) {
  const q = qty.trim() ? parseQty(qty) : 0;
  const s = sub.trim() ? parseQty(sub) : 0;
  return q === undefined || s === undefined || (!qty.trim() && !sub.trim())
    ? undefined
    : { qty: q, sub: s };
}

function TypeAmount({
  store,
  item,
  action,
  order,
  back,
  onClose,
}: {
  store: string;
  item: Item;
  action: "make" | "in";
  /** The order these goods belong to. */
  order?: string | undefined;
  back?: Back | undefined;
  onClose: () => void;
}) {
  const [qty, setQty] = useState("");
  const [sub, setSub] = useState("");
  const log = useLog(store, onClose);
  const value = readAmount(qty, sub);
  return (
    <Dialog open onOpenChange={(o) => !o && !log.pending && onClose()}>
      <DialogContent>
        <DialogTitle>{item.name}</DialogTitle>
        <DialogDescription>
          {back ? `Ghi bù ${backText(back)}. ` : ""}
          {action === "make" ? "Làm bao nhiêu?" : "Nhận bao nhiêu?"}
        </DialogDescription>
        <form
          className="space-y-4"
          onSubmit={(e) => {
            e.preventDefault();
            if (value)
              log.run({
                item,
                action,
                ...value,
                ...(order ? { order } : {}),
                ...(back ? { back } : {}),
              });
          }}
        >
          <AmountFields
            item={action === "make" ? { unit: item.batch_unit ?? "", sub_unit: null } : item}
            qty={qty}
            sub={sub}
            onQty={setQty}
            onSub={setSub}
          />
          <OperationError error={log.error} />
          <Button
            className="min-h-12 w-full"
            disabled={log.pending || !value || value.qty + value.sub === 0}
          >
            {log.pending ? "Đang ghi…" : "Ghi"}
          </Button>
        </form>
      </DialogContent>
    </Dialog>
  );
}

/** Finds one of about 70 items by typing a few letters, with or without Vietnamese marks. */
export function ItemPicker({
  items,
  disabled = false,
  onPick,
}: {
  items: Item[];
  disabled?: boolean;
  onPick: (i: Item) => void;
}) {
  const [q, setQ] = useState("");
  const found = items.filter((i) => plain(i.name).includes(plain(q)));
  return (
    <div className="space-y-2">
      <Input
        aria-label="Tìm món"
        placeholder="Gõ vài chữ để tìm món"
        className="h-11"
        value={q}
        onChange={(e) => setQ(e.target.value)}
      />
      <ul className="max-h-[45vh] divide-y overflow-y-auto rounded-lg border">
        {found.map((i) => (
          <li key={i.id}>
            <button
              type="button"
              className="min-h-12 w-full px-3 text-left hover:bg-muted disabled:opacity-50"
              disabled={disabled}
              onClick={() => onPick(i)}
            >
              {i.name}
            </button>
          </li>
        ))}
        {!found.length && (
          <li className="p-3 text-sm text-muted-foreground">Không thấy món này.</li>
        )}
      </ul>
    </div>
  );
}

function Arrivals({
  store,
  d,
  typed,
  back,
  onClose,
}: {
  store: string;
  d: StockDay;
  /** Straight to the list of items: no bill. */
  typed: boolean;
  back?: Back | undefined;
  onClose: () => void;
}) {
  const [typing, setTyping] = useState(typed);
  const [item, setItem] = useState<Item | null>(null);
  if (item)
    return (
      <TypeAmount
        store={store}
        item={item}
        action="in"
        order={d.orders.find((o) => o.item_id === item.id)?.id}
        back={back}
        onClose={() => setItem(null)}
      />
    );
  return (
    <Dialog open onOpenChange={(o) => !o && onClose()}>
      <DialogContent className="max-h-[90vh] overflow-y-auto">
        <DialogTitle>Nhập hàng</DialogTitle>
        <DialogDescription>
          {back && `Ghi bù ${backText(back)}. `}
          {typing ? "Chỉ dùng khi hàng không có bill." : "Hàng có bill hay không?"}
        </DialogDescription>
        {!typing ? (
          <div className="space-y-4">
            <BillPhoto store={store} back={back} onDone={onClose} />
            <Button
              variant="outline"
              className="min-h-14 w-full text-base"
              onClick={() => setTyping(true)}
            >
              Không có bill: gõ món
            </Button>
          </div>
        ) : (
          <div className="space-y-3">
            <ItemPicker
              items={d.items.filter((i) => i.kind === "bought" && i.is_active)}
              onPick={setItem}
            />
            <Button className="min-h-12 w-full" onClick={onClose}>
              Xong
            </Button>
          </div>
        )}
      </DialogContent>
    </Dialog>
  );
}

function GoneForm({
  store,
  d,
  kind,
  first,
  batch,
  back,
  onClose,
}: {
  store: string;
  d: StockDay;
  kind: "waste" | "out";
  first?: Item | undefined;
  batch?: string | undefined;
  back?: Back | undefined;
  onClose: () => void;
}) {
  const [item, setItem] = useState<Item | null>(first ?? null);
  const [qty, setQty] = useState("");
  const [sub, setSub] = useState("");
  const [reason, setReason] = useState<Waste | "">(batch ? "expired" : "");
  const [note, setNote] = useState("");
  const log = useLog(store, onClose);
  const value = readAmount(qty, sub);
  const waste = kind === "waste";
  return (
    <Dialog open onOpenChange={(o) => !o && !log.pending && onClose()}>
      <DialogContent className="max-h-[90vh] overflow-y-auto">
        <DialogTitle>{item ? `${ACTIONS[kind]}: ${item.name}` : ACTIONS[kind]}</DialogTitle>
        <DialogDescription>
          {back && `Ghi bù ${backText(back)}. `}
          {item ? "Ước lượng cũng được, không cần cân thật chuẩn." : "Chọn món."}
        </DialogDescription>
        {!item ? (
          <ItemPicker items={d.items.filter((i) => i.is_active)} onPick={setItem} />
        ) : (
          <form
            className="space-y-4"
            onSubmit={(e) => {
              e.preventDefault();
              if (!value) return;
              log.run({
                item,
                action: kind,
                ...value,
                note,
                ...(waste && reason ? { reason } : {}),
                ...(batch ? { batch } : {}),
                ...(back ? { back } : {}),
              });
            }}
          >
            <AmountFields item={item} qty={qty} sub={sub} onQty={setQty} onSub={setSub} />
            {waste && (
              <div className="flex flex-wrap gap-2" role="group" aria-label="Lý do">
                {(Object.entries(WASTE) as [Waste, string][]).map(([k, v]) => (
                  <Button
                    key={k}
                    type="button"
                    variant={reason === k ? "default" : "outline"}
                    aria-pressed={reason === k}
                    className="min-h-11"
                    onClick={() => setReason(k)}
                  >
                    {v}
                  </Button>
                ))}
              </div>
            )}
            {(!waste || reason === "other") && (
              <label className="block space-y-1 text-sm">
                <span>{waste ? "Lý do gì?" : "Ghi chú (không bắt buộc)"}</span>
                <Input
                  className="h-11"
                  maxLength={500}
                  value={note}
                  onChange={(e) => setNote(e.target.value)}
                />
              </label>
            )}
            <OperationError error={log.error} />
            <Button
              className="min-h-12 w-full"
              disabled={
                log.pending ||
                !value ||
                value.qty + value.sub === 0 ||
                (waste && (!reason || (reason === "other" && !note.trim())))
              }
            >
              {log.pending ? "Đang ghi…" : "Ghi"}
            </Button>
          </form>
        )}
      </DialogContent>
    </Dialog>
  );
}
