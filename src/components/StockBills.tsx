import { useRef, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { ConfirmButton } from "./ConfirmButton";
import { OperationError } from "./OperationalUI";
import { CARD, STOCK } from "./StockQuick";
import { useSave } from "./useSave";
import { Button } from "./ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";
import { Input } from "./ui/input";
import { dm, dmhm, hm } from "@/lib/checklist";
import { smallPhoto } from "@/lib/photo";
import { readOperationalFile, uploadOperationalFile } from "@/lib/operations.functions";
import {
  bySupplier,
  num,
  parseQty,
  plain,
  type Back,
  type Bill,
  type BillDoneInput,
  type Item,
  type StockDay,
} from "@/lib/stock";
import { addBill, finishBill, voidBill } from "@/lib/stock.functions";

/** Goods with a paper bill: staff only take its photo, Quản lý takes the goods in. */
export function BillPhoto({
  store,
  back,
  onDone,
}: {
  store: string;
  back?: Back | undefined;
  onDone: () => void;
}) {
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
      await add({ data: { id, store, paths, ...(back ? { back } : {}) } });
    },
    [STOCK],
    onDone,
    { doing: "Đang gửi ảnh bill…", done: () => "Đã gửi bill cho quản lý" },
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
  return useSave((id: string) => fn({ data: { id } }), [STOCK], undefined, {
    doing: "Đang bỏ…",
    done: () => "Đã bỏ bill",
  });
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
                {b.by}, {b.entered_at ? `ghi bù ${dmhm(b.at)}` : hm(b.at)} ·{" "}
                {b.done ? `${b.done_by} đã nhập số` : "chờ nhập số"}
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

/** Tapping the photo makes it big enough to read, in place, so that the list stays next to it. */
function BillImage({ path, big, onTap }: { path: string; big: boolean; onTap: () => void }) {
  const read = useServerFn(readOperationalFile);
  const q = useQuery({
    queryKey: ["v1-bill-photo", path],
    queryFn: () => read({ data: { path } }),
    // The link works for 60 seconds; a photo already shown stays.
    staleTime: Infinity,
    gcTime: 0,
    retry: false,
  });
  if (q.error) return <OperationError error={q.error.message} />;
  if (!q.data) return <p className="p-3 text-sm text-muted-foreground">Đang tải ảnh…</p>;
  return (
    <button
      type="button"
      className={`block ${big ? "w-[220%] cursor-zoom-out" : "w-full cursor-zoom-in"}`}
      aria-label={big ? "Thu nhỏ ảnh bill" : "Phóng to ảnh bill"}
      onClick={onTap}
    >
      <img src={q.data.url} alt="Bill nhập hàng" className="w-full" />
    </button>
  );
}

/** Quản lý and above, and Trưởng ca for the waiting ones: bills still to be taken in, of any day, or the finished ones of the day shown. */
export function BillList({ d, show }: { d: StockDay; show: "waiting" | "done" }) {
  const [open, setOpen] = useState<Bill | null>(null);
  // The oldest first: that is the order in which the goods came.
  const waiting = d.bills.filter((b) => !b.done).reverse();
  const done = d.bills.filter((b) => b.done);
  const row = (b: Bill) => (
    <li key={b.id} className="flex items-center justify-between gap-3 py-2 text-sm">
      <span>
        <span className="text-base">
          {b.supplier || "Bill"} ngày {dm(b.date)}
        </span>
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
      {show === "waiting" && waiting.length > 0 && (
        <section
          className="rounded-xl border border-amber-300 bg-amber-50 p-4"
          aria-label="Bill chưa gõ số"
        >
          <h2 className="font-semibold">Bill chưa gõ số ({waiting.length})</h2>
          <p className="text-sm">
            Hàng đã về và có ảnh bill, nhưng chưa có số trong app. Bấm Nhập hàng, nhìn ảnh rồi gõ
            số. Chưa gõ thì app chưa cộng số hàng này vào kho.
          </p>
          <ul className="divide-y divide-amber-200">{waiting.map(row)}</ul>
        </section>
      )}
      {show === "done" && done.length > 0 && (
        <section className={CARD} aria-label="Bill đã nhập">
          <h2 className="font-semibold">Ảnh bill đã nhập ({done.length})</h2>
          <ul className="divide-y">{done.map(row)}</ul>
        </section>
      )}
      {open && (
        <BillForm
          key={open.id}
          b={open}
          d={d}
          more={waiting.filter((x) => x.id !== open.id).length}
          onClose={() => setOpen(null)}
          onDone={() => setOpen(waiting.find((x) => x.id !== open.id) ?? null)}
        />
      )}
    </>
  );
}

function BillForm({
  b,
  d,
  more,
  onClose,
  onDone,
}: {
  b: Bill;
  d: StockDay;
  /** Other bills still waiting; saving goes straight to the next one. */
  more: number;
  onClose: () => void;
  onDone: () => void;
}) {
  const [big, setBig] = useState(false);
  const busy = useRef(false);
  return (
    <Dialog open onOpenChange={(o) => !o && !busy.current && onClose()}>
      <DialogContent
        className={`flex max-h-[94vh] flex-col gap-3 overflow-hidden ${b.done ? "" : "p-4 md:max-w-5xl"}`}
      >
        <DialogTitle>
          {b.supplier || "Bill"} ngày {dm(b.date)}
          {!b.done && more > 0 && ` (còn ${more} bill nữa)`}
        </DialogTitle>
        <DialogDescription>
          {b.by} chụp {dmhm(b.at)}
          {b.done && `, ${b.done_by} đã nhập`}. Chạm vào ảnh để phóng to.
        </DialogDescription>
        <div className={b.done ? "min-h-0" : "flex min-h-0 flex-col gap-3 md:grid md:grid-cols-2"}>
          <div
            className={`shrink-0 overflow-auto rounded-lg border bg-muted ${b.done ? "h-[70vh]" : "h-[34vh] md:h-[74vh]"}`}
          >
            {b.paths.map((p) => (
              <BillImage key={p} path={p} big={big} onTap={() => setBig(!big)} />
            ))}
          </div>
          {!b.done && <BillEntry b={b} d={d} more={more} busyRef={busy} onDone={onDone} />}
        </div>
      </DialogContent>
    </Dialog>
  );
}

/** Pick who delivered, untick what was crossed out, save. What was ordered is filled in already. */
function BillEntry({
  b,
  d,
  more,
  busyRef,
  onDone,
}: {
  b: Bill;
  d: StockDay;
  more: number;
  busyRef: { current: boolean };
  onDone: () => void;
}) {
  const [place, setPlace] = useState("");
  const [other, setOther] = useState<string | null>(null);
  const [find, setFind] = useState("");
  // The amount per item that is on the bill; an item that is not here is not on it.
  const [picked, setPicked] = useState<Record<string, string>>({});
  const items = d.items.filter((i) => i.kind === "bought" && i.is_active);
  const order = (i: Item) => d.orders.find((o) => o.item_id === i.id);
  const same = (a: string, c: string) => plain(a) === plain(c);
  const places = bySupplier(items)
    .filter((g) => g.supplier)
    .map((g) => ({ name: g.supplier, waiting: g.rows.filter(order).length }))
    .sort((x, y) => Number(!!y.waiting) - Number(!!x.waiting));

  const doneFn = useServerFn(finishBill);
  const save = useSave(
    (lines: BillDoneInput["lines"]) =>
      doneFn({ data: { bill: b.id, supplier: other?.trim() || place, lines } }),
    [STOCK],
    onDone,
  );
  const dropFn = useServerFn(voidBill);
  const drop = useSave((id: string) => dropFn({ data: { id } }), [STOCK], onDone);
  const busy = save.pending || drop.pending;
  busyRef.current = busy;

  const choose = (name: string) => {
    setOther(null);
    setFind("");
    setPlace(name);
    // What was added by hand stays; the filled-in orders change with the supplier.
    setPicked((p) => ({
      ...Object.fromEntries(
        items.filter((i) => p[i.id] !== undefined && !order(i)).map((i) => [i.id, p[i.id]!]),
      ),
      ...Object.fromEntries(
        items
          .filter((i) => same(i.supplier, name) && order(i))
          .map((i) => [i.id, num(order(i)!.qty)]),
      ),
    }));
  };
  const usual = (i: Item) => num(order(i)?.qty ?? i.last_in ?? i.order_min ?? 1);
  const toggle = (i: Item) => {
    setFind("");
    setPicked(({ [i.id]: was, ...rest }) =>
      was === undefined ? { ...rest, [i.id]: usual(i) } : rest,
    );
  };
  const step = (i: Item, by: number) =>
    setPicked((p) => ({
      ...p,
      [i.id]: num(Math.max(1, Math.round((parseQty(p[i.id] ?? "") ?? 0) * 100 + by * 100) / 100)),
    }));

  const on = items.filter((i) => picked[i.id] !== undefined);
  const bad = on.some((i) => !parseQty(picked[i.id]!));
  const here = place ? items.filter((i) => same(i.supplier, place)) : [];
  // One supplier brings one delivery: what was ordered there and did not come shows as "Sắp hết" again.
  const missing = here.filter((i) => order(i) && picked[i.id] === undefined);
  const list = find.trim()
    ? items.filter((i) => plain(i.name).includes(plain(find)))
    : [
        ...here.filter(order),
        ...here.filter((i) => !order(i)),
        ...on.filter((i) => !here.includes(i)),
      ];
  const chip = "min-h-11 shrink-0 rounded-full";
  return (
    <div className="flex min-h-0 flex-1 flex-col gap-3 md:h-[74vh]">
      <div className="min-h-0 flex-1 space-y-3 overflow-y-auto pr-1">
        <div role="group" aria-label="Bill của chỗ nào" className="flex flex-wrap gap-2">
          {places
            .filter((p) => (place ? same(p.name, place) : other === null))
            .map((p) => (
              <Button
                key={p.name}
                className={chip}
                variant={same(p.name, place) ? "default" : "outline"}
                aria-pressed={same(p.name, place)}
                onClick={() => (same(p.name, place) ? choose("") : choose(p.name))}
              >
                {p.name}
                {p.waiting > 0 && ` · đặt ${p.waiting} món`}
              </Button>
            ))}
          {place || other !== null ? (
            <Button variant="ghost" className="min-h-11" onClick={() => choose("")}>
              Đổi chỗ khác
            </Button>
          ) : (
            <Button variant="outline" className={chip} onClick={() => setOther("")}>
              + Chỗ mới
            </Button>
          )}
        </div>
        {other !== null && (
          <Input
            autoFocus
            aria-label="Tên chỗ giao"
            placeholder="Tên chỗ giao, ghi một lần, lần sau có sẵn"
            className="h-11"
            maxLength={60}
            value={other}
            onChange={(e) => setOther(e.target.value)}
          />
        )}
        <Input
          aria-label="Tìm món"
          placeholder={place ? "Món khác trên bill: gõ vài chữ" : "Hoặc gõ vài chữ tên món"}
          className="h-11"
          value={find}
          onChange={(e) => setFind(e.target.value)}
        />
        {list.length > 0 && (
          <ul className="divide-y rounded-lg border">
            {list.map((i) => {
              const v = picked[i.id];
              const o = order(i);
              const hint = o
                ? `đặt ${num(o.qty)} ${i.unit}`
                : i.last_in
                  ? `lần trước ${num(i.last_in)} ${i.unit}`
                  : i.unit;
              return (
                <li
                  key={i.id}
                  className={`flex items-center gap-1 px-3 ${v === undefined ? "" : "bg-primary/5"}`}
                >
                  <label className="flex min-h-14 flex-1 cursor-pointer items-center gap-3">
                    <input
                      type="checkbox"
                      className="size-5 shrink-0"
                      checked={v !== undefined}
                      onChange={() => toggle(i)}
                    />
                    <span>
                      {i.name}
                      <span className="block text-sm text-muted-foreground">
                        {hint}
                        {o && v === undefined && same(i.supplier, place) && ", không về"}
                      </span>
                    </span>
                  </label>
                  {v !== undefined && (
                    <>
                      <Button
                        variant="outline"
                        className="size-11 text-lg"
                        aria-label={`Bớt ${i.name}`}
                        onClick={() => step(i, -1)}
                      >
                        −
                      </Button>
                      <Input
                        inputMode="decimal"
                        aria-label={`${i.name}, ${i.unit}`}
                        className="h-11 w-16 px-1 text-center text-lg"
                        value={v}
                        onFocus={(e) => e.target.select()}
                        onChange={(e) => setPicked((p) => ({ ...p, [i.id]: e.target.value }))}
                      />
                      <Button
                        variant="outline"
                        className="size-11 text-lg"
                        aria-label={`Thêm ${i.name}`}
                        onClick={() => step(i, 1)}
                      >
                        +
                      </Button>
                    </>
                  )}
                </li>
              );
            })}
          </ul>
        )}
        {!list.length && find.trim() && (
          <p className="text-sm text-muted-foreground">
            Không thấy món này.{" "}
            {d.can_edit_items ? "Thêm món mới ở mục Danh sách món." : "Nhờ quản lý thêm món mới."}
          </p>
        )}
        <div className="flex flex-wrap gap-2">
          <ConfirmButton
            label="Không có món nào trong kho"
            title="Bill này không có món nào trong kho?"
            variant="ghost"
            disabled={busy}
            onConfirm={() => save.run([])}
          >
            Dùng cho bill sửa chữa, đồ lặt vặt. Ảnh bill vẫn được giữ.
          </ConfirmButton>
          {b.can_undo && (
            <ConfirmButton
              label="Bỏ bill này"
              title="Bỏ bill này?"
              variant="ghost"
              disabled={busy}
              onConfirm={() => drop.run(b.id)}
            >
              Dùng khi nhân viên chụp nhầm hoặc chụp trùng.
            </ConfirmButton>
          )}
        </div>
      </div>
      <OperationError error={save.error || drop.error} />
      <Button
        className="min-h-12 w-full shrink-0 text-base"
        disabled={busy || bad || !on.length}
        onClick={() =>
          save.run([
            ...on.map((i) => ({
              item: i.id,
              qty: parseQty(picked[i.id]!)!,
              ...(order(i) ? { order: order(i)!.id } : {}),
            })),
            ...missing.map((i) => ({ item: i.id, qty: 0, order: order(i)!.id })),
          ])
        }
      >
        {save.pending
          ? "Đang nhập…"
          : on.length
            ? `Nhập ${on.length} món${more ? ", sang bill sau" : ""}`
            : "Chọn món trên bill"}
      </Button>
    </div>
  );
}
