import { useRef, useState, type FormEvent } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useAuth } from "./AuthProvider";
import { OperationError } from "./OperationalUI";
import { useSave } from "./useSave";
import { Button } from "./ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";
import { Input } from "./ui/input";
import { dmhm, hm } from "@/lib/checklist";
import {
  ACTIONS,
  amount,
  num,
  parseQty,
  WASTE,
  type Item,
  type LogInput,
  type Move,
  type Order,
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

/** The same entry sent again after a lost connection keeps its id, so it is written once. */
function useLog(store: string, onDone?: () => void) {
  const fn = useServerFn(logStock);
  const last = useRef<{ key: string; id: string } | null>(null);
  const save = useSave(
    async (d: Omit<LogInput, "id" | "store">) => {
      const key = JSON.stringify(d);
      if (last.current?.key !== key) last.current = { key, id: crypto.randomUUID() };
      await fn({ data: { ...d, store, id: last.current.id } });
      last.current = null;
    },
    [STOCK],
    onDone,
  );
  return save;
}

type Open = { kind: "in" | "last" } | { kind: "waste" | "out"; item?: Item; batch?: string } | null;

export function StockQuick({ store, d }: { store: string; d: StockDay }) {
  const log = useLog(store);
  const doneFn = useServerFn(finishBatch);
  const finish = useSave((id: string) => doneFn({ data: { id } }), [STOCK]);
  const [open, setOpen] = useState<Open>(null);
  const [typing, setTyping] = useState<Item | null>(null);
  const made = d.items.filter((i) => i.kind === "made" && i.is_active);
  const off = d.must_punch || log.pending;
  const make = (i: Item, qty: number) => log.run({ item: i.id, action: "make", qty });
  return (
    <div className="space-y-5">
      {d.must_punch && (
        <p role="note" className="rounded-xl border border-amber-300 bg-amber-50 p-4 text-sm">
          Quét QR ở quầy và bấm <b>Vào ca</b> trước, rồi mới ghi được.
        </p>
      )}
      {d.expiring.map((m) => (
        <Expiring
          key={m.id}
          m={m}
          disabled={d.must_punch || finish.pending}
          onFinished={() => finish.run(m.id)}
          onWaste={() => {
            const item = d.items.find((i) => i.id === m.item_id);
            setOpen({ kind: "waste", ...(item ? { item } : {}), batch: m.id });
          }}
        />
      ))}
      <OperationError error={log.error || finish.error} />
      <section aria-label="Vừa làm xong">
        <h2 className="mb-2 font-semibold">Vừa làm xong</h2>
        <div className="grid grid-cols-2 gap-3">
          {made.map((i) =>
            i.tap === "pick" ? (
              <div key={i.id} className={`${CARD} col-span-2`}>
                <p className="mb-2 flex justify-between">
                  <b className="text-lg">{i.name}</b>
                  <span className="text-sm text-muted-foreground">mấy {i.batch_unit}?</span>
                </p>
                <div className="grid grid-cols-6 gap-2">
                  {[1, 2, 3, 4, 5, 6].map((n) => (
                    <Button
                      key={n}
                      variant="outline"
                      className="h-12 px-0 text-lg"
                      aria-label={`${i.name} ${n} ${i.batch_unit}`}
                      disabled={off}
                      onClick={() => make(i, n)}
                    >
                      {n}
                    </Button>
                  ))}
                </div>
              </div>
            ) : (
              <BigButton
                key={i.id}
                title={i.name}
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
      </section>
      <section aria-label="Việc khác">
        <h2 className="mb-2 font-semibold">Việc khác</h2>
        <div className="grid grid-cols-2 gap-3">
          <BigButton
            title="Hàng về"
            sub={d.orders.length ? `đang chờ ${d.orders.length} món` : "ghi hàng vừa nhận"}
            disabled={off}
            onClick={() => setOpen({ kind: "in" })}
          />
          <BigButton
            title="Đổ bỏ"
            sub="hỏng, hết hạn"
            disabled={off}
            onClick={() => setOpen({ kind: "waste" })}
          />
          <BigButton
            title="Mở chai cuối"
            sub="gói cuối, hộp cuối"
            disabled={off}
            onClick={() => setOpen({ kind: "last" })}
          />
          <BigButton
            title="Chuyển quán"
            sub="đưa sang quán kia"
            disabled={off}
            onClick={() => setOpen({ kind: "out" })}
          />
        </div>
      </section>
      <section aria-label="Đã ghi hôm nay">
        <h2 className="mb-2 font-semibold">Đã ghi hôm nay ({d.moves.length})</h2>
        <MoveList moves={d.moves} />
      </section>
      {typing && (
        <TypeAmount store={store} item={typing} action="make" onClose={() => setTyping(null)} />
      )}
      {open?.kind === "in" && <Arrivals store={store} d={d} onClose={() => setOpen(null)} />}
      {open?.kind === "last" && <LastOne store={store} d={d} onClose={() => setOpen(null)} />}
      {(open?.kind === "waste" || open?.kind === "out") && (
        <GoneForm
          store={store}
          d={d}
          kind={open.kind}
          first={open.item}
          batch={open.batch}
          onClose={() => setOpen(null)}
        />
      )}
    </div>
  );
}

function BigButton({
  title,
  sub,
  disabled,
  onClick,
}: {
  title: string;
  sub: string;
  disabled: boolean;
  onClick: () => void;
}) {
  return (
    <button
      type="button"
      className="min-h-20 rounded-xl border bg-card p-4 text-left hover:bg-muted active:bg-muted disabled:opacity-50"
      disabled={disabled}
      onClick={onClick}
    >
      <span className="block text-lg leading-tight font-semibold">{title}</span>
      <span className="text-sm text-muted-foreground">{sub}</span>
    </button>
  );
}

function Expiring({
  m,
  disabled,
  onFinished,
  onWaste,
}: {
  m: Move;
  disabled: boolean;
  onFinished: () => void;
  onWaste: () => void;
}) {
  const over = m.expires_at! < new Date().toISOString();
  return (
    <section
      role="note"
      className={`rounded-xl border p-4 text-sm ${over ? "border-red-300 bg-red-50" : "border-amber-300 bg-amber-50"}`}
    >
      <p className="text-base font-semibold">
        {m.item} {over ? "đã hết hạn" : "sắp hết hạn"}
      </p>
      <p>
        Làm {dmhm(m.at)}, dùng đến {dmhm(m.expires_at!)}
      </p>
      <div className="mt-3 flex gap-2">
        <Button
          variant="outline"
          className="min-h-11 flex-1"
          disabled={disabled}
          onClick={onFinished}
        >
          Đã dùng hết
        </Button>
        <Button variant="outline" className="min-h-11 flex-1" disabled={disabled} onClick={onWaste}>
          Đổ bỏ
        </Button>
      </div>
    </section>
  );
}

/** One entry as a sentence: "PA, 14:20, dùng đến 28/12 14:20". */
export function moveInfo(m: Move) {
  return [
    `${m.by}, ${hm(m.at)}`,
    m.ordered !== null && m.ordered !== m.qty && `đặt ${num(m.ordered)}`,
    m.expires_at && `dùng đến ${dmhm(m.expires_at)}`,
    m.reason && WASTE[m.reason].toLowerCase(),
    m.note,
  ]
    .filter(Boolean)
    .join(", ");
}

function MoveList({ moves }: { moves: Move[] }) {
  const fn = useServerFn(fixStock);
  const undo = useSave((move: string) => fn({ data: { move, reason: "" } }), [STOCK]);
  if (!moves.length)
    return <p className={`${CARD} text-sm text-muted-foreground`}>Chưa ghi gì hôm nay.</p>;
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
                onClick={() => undo.run(m.id)}
              >
                Hoàn tác
              </Button>
            )}
          </li>
        ))}
      </ul>
      <p className="mt-2 text-xs text-muted-foreground">
        Ghi nhầm thì bấm Hoàn tác trong 10 phút. Sau đó nhờ quản lý sửa.
      </p>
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
  onClose,
}: {
  store: string;
  item: Item;
  action: "make" | "in";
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
          {action === "make" ? "Vừa làm bao nhiêu?" : "Vừa nhận bao nhiêu?"}
        </DialogDescription>
        <form
          className="space-y-4"
          onSubmit={(e) => {
            e.preventDefault();
            if (value) log.run({ item: item.id, action, ...value });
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
const plain = (s: string) =>
  s
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .replace(/[đĐ]/g, "d")
    .toLowerCase()
    .trim();

function Arrivals({ store, d, onClose }: { store: string; d: StockDay; onClose: () => void }) {
  const [other, setOther] = useState(false);
  const [item, setItem] = useState<Item | null>(null);
  const bought = d.items.filter((i) => i.kind === "bought" && i.is_active);
  if (item)
    return <TypeAmount store={store} item={item} action="in" onClose={() => setItem(null)} />;
  return (
    <Dialog open onOpenChange={(o) => !o && onClose()}>
      <DialogContent className="max-h-[90vh] overflow-y-auto">
        <DialogTitle>Hàng về</DialogTitle>
        <DialogDescription>
          {d.orders.length
            ? "Quản lý đã đặt những món này. Đủ thì bấm Đủ, thiếu thì gõ số nhận được."
            : "Không có món nào đang chờ. Chọn món vừa nhận."}
        </DialogDescription>
        <div className="space-y-3">
          {d.orders.map((o) => (
            <Arrival key={o.id} store={store} o={o} />
          ))}
          {d.orders.length > 0 && !other ? (
            <Button variant="outline" className="min-h-12 w-full" onClick={() => setOther(true)}>
              Món khác, không có trong danh sách trên
            </Button>
          ) : (
            <ItemPicker items={bought} onPick={setItem} />
          )}
          <Button className="min-h-12 w-full" onClick={onClose}>
            Nhận xong
          </Button>
        </div>
      </DialogContent>
    </Dialog>
  );
}

function Arrival({ store, o }: { store: string; o: Order }) {
  const [short, setShort] = useState<string | null>(null);
  const log = useLog(store);
  const got = short === null ? undefined : parseQty(short);
  const save = (qty: number) => log.run({ item: o.item_id, action: "in", qty, order: o.id });
  const submit = (e: FormEvent) => {
    e.preventDefault();
    if (got !== undefined) save(got);
  };
  return (
    <div className={CARD}>
      <div className="flex items-center justify-between gap-2">
        <span>
          <b>{o.item}</b>
          <span className="block text-sm text-muted-foreground">
            đặt {num(o.qty)} {o.unit}
          </span>
        </span>
        {short === null && (
          <span className="flex gap-2">
            <Button
              variant="outline"
              className="min-h-11"
              aria-label={`${o.item} thiếu`}
              disabled={log.pending}
              onClick={() => setShort("")}
            >
              Thiếu
            </Button>
            <Button
              className="min-h-11 px-6"
              aria-label={`${o.item} đủ`}
              disabled={log.pending}
              onClick={() => save(o.qty)}
            >
              Đủ
            </Button>
          </span>
        )}
      </div>
      {short !== null && (
        <form className="mt-3 flex items-end gap-2" onSubmit={submit}>
          <label className="flex-1 space-y-1 text-sm">
            <span>Nhận được mấy {o.unit}? Không có thì gõ 0</span>
            <Input
              autoFocus
              inputMode="decimal"
              className="h-11"
              value={short}
              onChange={(e) => setShort(e.target.value)}
            />
          </label>
          <Button className="min-h-11" disabled={log.pending || got === undefined}>
            Ghi
          </Button>
        </form>
      )}
      <OperationError error={log.error} />
    </div>
  );
}

function LastOne({ store, d, onClose }: { store: string; d: StockDay; onClose: () => void }) {
  const log = useLog(store, onClose);
  return (
    <Dialog open onOpenChange={(o) => !o && !log.pending && onClose()}>
      <DialogContent>
        <DialogTitle>Mở chai cuối, gói cuối</DialogTitle>
        <DialogDescription>Chọn món, quản lý sẽ thấy để đặt thêm.</DialogDescription>
        <ItemPicker
          items={d.items.filter((i) => i.kind === "bought" && i.is_active)}
          disabled={log.pending}
          onPick={(i) => log.run({ item: i.id, action: "last" })}
        />
        <OperationError error={log.error} />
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
  onClose,
}: {
  store: string;
  d: StockDay;
  kind: "waste" | "out";
  first?: Item | undefined;
  batch?: string | undefined;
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
                item: item.id,
                action: kind,
                ...value,
                note,
                ...(waste && reason ? { reason } : {}),
                ...(batch ? { batch } : {}),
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
