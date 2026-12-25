import { useState, type ReactNode } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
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
import {
  ACTIONS,
  amount,
  bySupplier,
  countCsv,
  netAmount,
  num,
  orderText,
  parseQty,
  type Action,
  type Change,
  type Line,
  type Move,
  type Need,
  type StockReport,
} from "@/lib/stock";
import {
  cancelOrder,
  fixCount,
  fixStock,
  getStockReport,
  orderStock,
  reopenCount,
} from "@/lib/stock.functions";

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
  onOrder,
}: {
  store: string;
  date: string | undefined;
  onDate: (d: string) => void;
  onOrder: () => void;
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
  return (
    <div className="space-y-4">
      <Input
        type="date"
        aria-label="Xem ngày"
        className="h-11 max-w-44"
        value={d.date}
        max={d.today}
        onChange={(e) => e.target.value && onDate(e.target.value)}
      />
      <BillList d={d} show="waiting" />
      {isToday && <Running need={r.need.filter((n) => n.why)} onOrder={onOrder} />}
      <CountResult r={r} today={isToday} onFix={setFixing} onDate={onDate} />
      {(["in", "make", "waste", "out", "last"] as Action[]).map((a) => {
        const list = d.moves.filter((m) => m.action === a);
        const always = a === "in" || a === "make" || a === "waste";
        return (
          (list.length > 0 || always) && (
            <Block key={a} title={`${TITLES[a]}${list.length ? ` (${list.length})` : ""}`}>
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
              {!list.length && <p className="text-sm text-muted-foreground">Chưa có gì.</p>}
            </Block>
          )
        );
      })}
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
const TITLES: Record<Action, string> = {
  ...ACTIONS,
  in: "Hàng đã nhập",
  make: "Đã ủ, đã làm",
  waste: "Hàng xuất: hỏng, đổ bỏ",
  out: "Hàng xuất: chuyển sang quán kia",
};

/** What is running out now, in one look; amounts and suppliers are on "Cần đặt". */
function Running({ need, onOrder }: { need: Need[]; onOrder: () => void }) {
  return (
    <Block title={need.length ? `Sắp hết (${need.length} món)` : "Sắp hết"}>
      {need.slice(0, 6).map((n) => (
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
      {need.length ? (
        <Button className="mt-2 min-h-11 w-full" onClick={onOrder}>
          {need.length > 6 ? `Xem đủ ${need.length} món và đặt hàng` : "Đặt hàng"}
        </Button>
      ) : (
        <p className="text-sm text-muted-foreground">Không có món nào sắp hết.</p>
      )}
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
  const lines = [
    ...r.lines.filter((l) => l.odd),
    ...r.lines.filter((l) => !l.odd && (l.used ?? 0) > 0),
    ...r.lines.filter((l) => !l.odd && !((l.used ?? 0) > 0)),
  ];
  const odd = r.lines.filter((l) => l.odd).length;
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

type Sent = { text: string; copied: boolean };
/** What is out, below its level or on its last bottle, one block per supplier so that one delivery carries everything. */
export function StockOrder({ store }: { store: string }) {
  const { access } = useAuth();
  const day = useStockDay(store);
  const report = useStockReport(store);
  const [sent, setSent] = useState<Sent | null>(null);
  const cancelFn = useServerFn(cancelOrder);
  const cancel = useSave((id: string) => cancelFn({ data: { id } }), [STOCK]);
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
  const r = report.data;
  const items = day.data.items;
  const name = access?.stores.find((s) => s.id === store)?.store_name ?? "";
  const waiting = bySupplier(
    day.data.orders.map((o) => ({
      ...o,
      supplier: items.find((i) => i.id === o.item_id)?.supplier ?? "",
    })),
  );
  const copy = async (text: string) => {
    let copied = false;
    try {
      await navigator.clipboard.writeText(text);
      copied = true;
    } catch {
      // The browser refused: the text is shown to copy by hand.
    }
    setSent({ text, copied });
  };
  return (
    <div className="space-y-4">
      <p className="text-sm text-muted-foreground">
        {r.last_count
          ? `Theo lần kiểm ${dm(r.last_count.date)}, ${r.last_count.by} gửi lúc ${hm(r.last_count.at)}.`
          : "Chưa có lần kiểm hàng nào."}
      </p>
      {sent && (
        <div role="status" className="rounded-xl border border-emerald-300 bg-emerald-50 p-4">
          <p className="font-medium">
            {sent.copied ? "Đã chép đơn. Mở Zalo và dán gửi." : "Chép tay đoạn này gửi Zalo:"}
          </p>
          <pre className="mt-2 whitespace-pre-wrap font-sans text-sm">{sent.text}</pre>
        </div>
      )}
      {!r.need.length && (
        <Block title="Cần đặt">
          <p className="text-sm text-muted-foreground">Không có món nào cần đặt.</p>
        </Block>
      )}
      {bySupplier(r.need).map((g) => (
        <SupplierOrder
          key={g.supplier.toLowerCase()}
          store={store}
          name={name}
          supplier={g.supplier}
          rows={g.rows}
          copy={copy}
        />
      ))}
      {waiting.length > 0 && (
        <h2 className="pt-2 font-semibold">Đã đặt, chờ hàng về ({day.data.orders.length})</h2>
      )}
      <OperationError error={cancel.error} />
      {waiting.map((g) => (
        <Block key={g.supplier.toLowerCase()} title={g.supplier || "Chưa ghi mua ở đâu"}>
          {g.rows.map((o) => (
            <div
              key={o.id}
              className="flex items-center justify-between gap-3 border-t py-2 text-sm first-of-type:border-0"
            >
              <span>
                <span className="text-base">
                  {o.item}: {num(o.qty)} {o.unit}
                </span>
                <span className="block text-muted-foreground">
                  {o.by} đặt {dmhm(o.at)}
                </span>
              </span>
              <Button
                variant="outline"
                className="min-h-11"
                aria-label={`Bỏ đặt ${o.item}`}
                disabled={cancel.pending}
                onClick={() => cancel.run(o.id)}
              >
                Bỏ đặt
              </Button>
            </div>
          ))}
          <Button
            variant="outline"
            className="mt-2 min-h-11 w-full"
            onClick={() => void copy(orderText(name, g.rows))}
          >
            Chép lại đơn
          </Button>
        </Block>
      ))}
    </div>
  );
}

function SupplierOrder({
  store,
  name,
  supplier,
  rows,
  copy,
}: {
  store: string;
  name: string;
  supplier: string;
  rows: Need[];
  copy: (text: string) => Promise<void>;
}) {
  const [qty, setQty] = useState<Record<string, string>>({});
  const orderFn = useServerFn(orderStock);
  const save = useSave(
    (lines: { item: string; qty: number }[]) => orderFn({ data: { store, lines } }),
    [STOCK],
    () => setQty({}),
  );
  const typed = (n: Need) => qty[n.item_id] ?? (n.suggest ? num2(n.suggest) : "");
  const chosen = rows.filter((n) => typed(n).trim() && parseQty(typed(n)) !== 0);
  const bad = chosen.some((n) => parseQty(typed(n)) === undefined);
  const need = rows.filter((n) => n.why);
  const more = rows.filter((n) => !n.why);
  const row = (n: Need) => (
    <label
      key={n.item_id}
      className="flex items-center justify-between gap-3 border-t py-2 first-of-type:border-0"
    >
      <span>
        {n.item}
        <span
          className={`block text-sm ${n.why === "out" ? "font-medium text-red-700" : "text-muted-foreground"}`}
        >
          {why(n)}
        </span>
      </span>
      <span className="flex shrink-0 items-center gap-2 text-sm text-muted-foreground">
        <Input
          inputMode="decimal"
          aria-label={`Đặt ${n.item}, ${n.unit}`}
          className="h-11 w-20 text-center text-lg text-foreground"
          value={typed(n)}
          onChange={(e) => setQty((q) => ({ ...q, [n.item_id]: e.target.value }))}
        />
        <span className="w-9">{n.unit}</span>
      </span>
    </label>
  );
  return (
    <Block title={`${supplier || "Chưa ghi mua ở đâu"} (cần đặt ${need.length})`}>
      {need.map(row)}
      {more.length > 0 && (
        <details className="mt-1 border-t pt-1">
          <summary className="flex min-h-11 cursor-pointer items-center text-sm text-primary">
            + Gom thêm món khác của {supplier} ({more.length})
          </summary>
          {more.map(row)}
        </details>
      )}
      <OperationError error={save.error} />
      <Button
        className="mt-2 min-h-12 w-full"
        disabled={save.pending || bad || !chosen.length}
        onClick={() => {
          const lines = chosen.map((n) => ({ ...n, qty: parseQty(typed(n))! }));
          // Copied inside the tap itself: Safari refuses the clipboard after waiting for the server.
          void copy(orderText(name, lines));
          save.run(lines.map((l) => ({ item: l.item_id, qty: l.qty })));
        }}
      >
        Chép đơn {chosen.length} món
      </Button>
    </Block>
  );
}
