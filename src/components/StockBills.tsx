import { useRef, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { ConfirmButton } from "./ConfirmButton";
import { OperationError } from "./OperationalUI";
import { CARD, ItemPicker, STOCK } from "./StockQuick";
import { useSave } from "./useSave";
import { Button } from "./ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";
import { Input } from "./ui/input";
import { dm, dmhm, hm } from "@/lib/checklist";
import { smallPhoto } from "@/lib/photo";
import { readOperationalFile, uploadOperationalFile } from "@/lib/operations.functions";
import { bySupplier, num, parseQty, type Bill, type Item, type StockDay } from "@/lib/stock";
import { addBill, finishBill, voidBill } from "@/lib/stock.functions";

/** Goods with a paper bill: staff only take its photo, Quản lý takes the goods in. */
export function BillPhoto({ store, onDone }: { store: string; onDone: () => void }) {
  const upload = useServerFn(uploadOperationalFile);
  const add = useServerFn(addBill);
  const pick = useRef<HTMLInputElement>(null);
  const save = useSave(
    async (files: File[]) => {
      if (files.length > 6) throw new Error("Chọn tối đa 6 ảnh cho một bill.");
      const id = crypto.randomUUID();
      const paths: string[] = [];
      for (const f of files) {
        const data = new FormData();
        data.set("file", await smallPhoto(f));
        data.set("kind", "bills");
        data.set("id", id);
        data.set("store", store);
        paths.push((await upload({ data })).path);
      }
      await add({ data: { id, store, paths } });
    },
    [STOCK],
    onDone,
  );
  return (
    <div className="space-y-2">
      <input
        ref={pick}
        type="file"
        multiple
        accept="image/*"
        aria-label="Ảnh bill"
        className="hidden"
        onChange={(e) => {
          const files = [...(e.target.files ?? [])];
          e.target.value = "";
          if (files.length) save.run(files);
        }}
      />
      <Button
        className="min-h-14 w-full text-base"
        disabled={save.pending}
        onClick={() => pick.current?.click()}
      >
        {save.pending ? "Đang gửi ảnh…" : "Có bill: chụp ảnh bill"}
      </Button>
      <p className="text-sm text-muted-foreground">
        Đếm hàng và tick lên bill trước, thiếu món nào thì gạch món đó, rồi chụp. Không phải gõ gì.
      </p>
      <OperationError error={save.error} />
    </div>
  );
}

function useVoid() {
  const fn = useServerFn(voidBill);
  return useSave((id: string) => fn({ data: { id } }), [STOCK]);
}
/** Staff: the bills sent today. */
export function BillsSent({ bills }: { bills: Bill[] }) {
  const drop = useVoid();
  if (!bills.length) return null;
  return (
    <>
      <OperationError error={drop.error} />
      <ul className="mb-3 divide-y rounded-xl border bg-card px-4">
        {bills.map((b) => (
          <li key={b.id} className="flex items-center justify-between gap-3 py-3 text-sm">
            <span>
              <b className="text-base">Bill nhập hàng</b>
              <span className="block text-muted-foreground">
                {b.by}, {hm(b.at)} · {b.done ? "quản lý đã nhập" : "chờ quản lý nhập"}
              </span>
            </span>
            {b.can_undo && (
              <Button
                variant="outline"
                className="min-h-11 shrink-0"
                aria-label="Hoàn tác bill"
                disabled={drop.pending}
                onClick={() => drop.run(b.id)}
              >
                Hoàn tác
              </Button>
            )}
          </li>
        ))}
      </ul>
    </>
  );
}

function BillImage({ path }: { path: string }) {
  const read = useServerFn(readOperationalFile);
  const q = useQuery({
    queryKey: ["v1-bill-photo", path],
    queryFn: () => read({ data: { path } }),
    // The link works for 60 seconds.
    staleTime: 50_000,
    gcTime: 50_000,
    refetchOnWindowFocus: false,
    retry: false,
  });
  if (q.error) return <OperationError error={q.error.message} />;
  if (!q.data) return <p className="text-sm text-muted-foreground">Đang tải ảnh…</p>;
  return (
    <a href={q.data.url} target="_blank" rel="noopener noreferrer" className="block">
      <img
        src={q.data.url}
        alt="Bill nhập hàng"
        className="max-h-[60vh] w-full rounded-lg border bg-muted object-contain"
      />
      <span className="text-sm text-primary underline">Mở ảnh to</span>
    </a>
  );
}

/** Quản lý and above: bills still to be taken in, of any day, then the finished ones of the day shown. */
export function BillList({ d }: { d: StockDay }) {
  const [open, setOpen] = useState<Bill | null>(null);
  const waiting = d.bills.filter((b) => !b.done);
  const done = d.bills.filter((b) => b.done);
  const row = (b: Bill) => (
    <li key={b.id} className="flex items-center justify-between gap-3 py-2 text-sm">
      <span>
        <span className="text-base">Bill ngày {dm(b.date)}</span>
        <span className="block text-muted-foreground">
          {b.by} chụp {dmhm(b.at)}
          {b.done && `, ${b.done_by} đã nhập`}
        </span>
      </span>
      <Button
        variant={b.done ? "outline" : "default"}
        className="min-h-11 shrink-0"
        onClick={() => setOpen(b)}
      >
        {b.done ? "Xem ảnh" : "Nhập hàng"}
      </Button>
    </li>
  );
  return (
    <>
      {waiting.length > 0 && (
        <section
          className="rounded-xl border border-amber-300 bg-amber-50 p-4"
          aria-label="Bill chờ nhập"
        >
          <h2 className="font-semibold">Bill chờ nhập ({waiting.length})</h2>
          <p className="text-sm">Nhập xong thì số đã dùng và món cần đặt mới đúng.</p>
          <ul className="divide-y divide-amber-200">{waiting.map(row)}</ul>
        </section>
      )}
      {done.length > 0 && (
        <section className={CARD} aria-label="Bill đã nhập">
          <h2 className="font-semibold">Bill đã nhập</h2>
          <ul className="divide-y">{done.map(row)}</ul>
        </section>
      )}
      {open && <BillForm key={open.id} b={open} d={d} onClose={() => setOpen(null)} />}
    </>
  );
}

type Row = {
  item: string;
  name: string;
  unit: string;
  order?: string;
  ordered?: number;
  supplier: string;
  qty: string;
  on: boolean;
};
function BillForm({ b, d, onClose }: { b: Bill; d: StockDay; onClose: () => void }) {
  const [rows, setRows] = useState<Row[]>(() =>
    d.orders.map((o) => ({
      item: o.item_id,
      name: o.item,
      unit: o.unit,
      order: o.id,
      ordered: o.qty,
      supplier: d.items.find((i) => i.id === o.item_id)?.supplier ?? "",
      qty: num(o.qty),
      on: false,
    })),
  );
  const [adding, setAdding] = useState(!d.orders.length);
  const doneFn = useServerFn(finishBill);
  const save = useSave(
    (lines: { item: string; qty: number; order?: string }[]) =>
      doneFn({ data: { bill: b.id, lines } }),
    [STOCK],
    onClose,
  );
  const dropFn = useServerFn(voidBill);
  const drop = useSave((id: string) => dropFn({ data: { id } }), [STOCK], onClose);
  const set = (item: string, x: Partial<Row>) =>
    setRows((l) => l.map((r) => (r.item === item ? { ...r, ...x } : r)));
  const on = rows.filter((r) => r.on);
  const bad = on.some((r) => {
    const q = parseQty(r.qty);
    return q === undefined || (q === 0 && !r.order);
  });
  // One supplier brings one delivery: what was ordered there and did not come goes back to "Cần đặt".
  const place = (x: Row) => x.supplier.trim().toLowerCase();
  const missing = rows.filter(
    (x) => !x.on && x.order && x.supplier && on.some((y) => place(y) === place(x)),
  );
  const left = d.items.filter(
    (i) => i.kind === "bought" && i.is_active && !rows.some((r) => r.item === i.id),
  );
  const pick = (i: Item) => {
    setRows((l) => [
      ...l,
      { item: i.id, name: i.name, unit: i.unit, supplier: i.supplier, qty: "", on: true },
    ]);
    setAdding(false);
  };
  const busy = save.pending || drop.pending;
  return (
    <Dialog open onOpenChange={(o) => !o && !busy && onClose()}>
      <DialogContent className="max-h-[92vh] overflow-y-auto">
        <DialogTitle>Bill ngày {dm(b.date)}</DialogTitle>
        <DialogDescription>
          {b.by} chụp {dmhm(b.at)}
          {b.done && `, ${b.done_by} đã nhập`}
        </DialogDescription>
        {b.paths.map((p) => (
          <BillImage key={p} path={p} />
        ))}
        {!b.done && (
          <div className="space-y-3">
            {rows.length > 0 && (
              <p className="text-sm">
                Tick món có trên bill này. Thiếu thì sửa số. Món bị gạch thì bỏ tick, app sẽ nhắc
                đặt lại.
              </p>
            )}
            {bySupplier(rows).map((g) => (
              <section key={g.supplier.toLowerCase()} className="rounded-lg border px-3 pt-2">
                <div className="flex min-h-11 items-center justify-between gap-2">
                  <h3 className="font-medium">{g.supplier || "Chưa ghi mua ở đâu"}</h3>
                  {g.rows.some((r) => !r.on) && (
                    <Button
                      variant="outline"
                      className="min-h-11 shrink-0"
                      aria-label={`Đủ hết ${g.supplier}`.trim()}
                      onClick={() =>
                        setRows((l) => l.map((r) => (g.rows.includes(r) ? { ...r, on: true } : r)))
                      }
                    >
                      Đủ hết
                    </Button>
                  )}
                </div>
                <ul className="divide-y">
                  {g.rows.map((r) => (
                    <li key={r.item} className="flex items-center justify-between gap-2 py-2">
                      <label className="flex min-h-11 flex-1 items-center gap-3">
                        <input
                          type="checkbox"
                          className="size-5 shrink-0"
                          checked={r.on}
                          onChange={(e) => set(r.item, { on: e.target.checked })}
                        />
                        <span>
                          {r.name}
                          {r.ordered !== undefined && (
                            <span className="block text-sm text-muted-foreground">
                              đặt {num(r.ordered)}
                            </span>
                          )}
                        </span>
                      </label>
                      <Input
                        inputMode="decimal"
                        aria-label={`${r.name}, ${r.unit}`}
                        className="h-11 w-20 text-center text-lg"
                        value={r.qty}
                        onChange={(e) => set(r.item, { qty: e.target.value, on: true })}
                      />
                      <span className="w-9 text-sm text-muted-foreground">{r.unit}</span>
                    </li>
                  ))}
                </ul>
              </section>
            ))}
            {adding ? (
              <ItemPicker items={left} onPick={pick} />
            ) : (
              <Button variant="outline" className="min-h-11 w-full" onClick={() => setAdding(true)}>
                Thêm món khác trên bill
              </Button>
            )}
            <OperationError error={save.error || drop.error} />
            <Button
              className="min-h-12 w-full"
              disabled={busy || bad || !on.length}
              onClick={() =>
                save.run(
                  [...on, ...missing.map((r) => ({ ...r, qty: "0" }))].map((r) => ({
                    item: r.item,
                    qty: parseQty(r.qty)!,
                    ...(r.order ? { order: r.order } : {}),
                  })),
                )
              }
            >
              {save.pending ? "Đang nhập…" : `Nhập ${on.length} món`}
            </Button>
            <div className="flex flex-wrap justify-between gap-2">
              <ConfirmButton
                label="Không có món nào trong kho"
                title="Bill này không có món nào trong kho?"
                variant="outline"
                disabled={busy}
                onConfirm={() => save.run([])}
              >
                Dùng cho bill sửa chữa, đồ lặt vặt. Ảnh bill vẫn được giữ.
              </ConfirmButton>
              <ConfirmButton
                label="Bỏ bill này"
                title="Bỏ bill này?"
                variant="outline"
                disabled={busy}
                onConfirm={() => drop.run(b.id)}
              >
                Dùng khi nhân viên chụp nhầm hoặc chụp trùng.
              </ConfirmButton>
            </div>
          </div>
        )}
      </DialogContent>
    </Dialog>
  );
}
