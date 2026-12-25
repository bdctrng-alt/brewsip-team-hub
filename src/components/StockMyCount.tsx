import { useState } from "react";
import { useServerFn } from "@tanstack/react-start";
import { OperationError } from "./OperationalUI";
import { AmountFields, readAmount, STOCK } from "./StockQuick";
import { useSave } from "./useSave";
import { Button } from "./ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";
import { Input } from "./ui/input";
import {
  amount,
  entryHint,
  entryState,
  LATE_ORDER,
  MISCOUNT,
  num,
  plain,
  type MyLine,
  type StockDay,
} from "@/lib/stock";
import { fixCount } from "@/lib/stock.functions";

/** The numbers one sent oneself: tap an item to correct it, until Ra ca (SQL 78). */
export function MyCount({ d }: { d: StockDay }) {
  const [q, setQ] = useState("");
  const [open, setOpen] = useState<MyLine | null>(null);
  const mine = d.count?.mine;
  if (!d.count || !mine) return null;
  return (
    <div className="space-y-2">
      <Input
        aria-label="Tìm món cần sửa"
        placeholder="Gõ vài chữ để tìm món"
        className="h-11 bg-background"
        value={q}
        onChange={(e) => setQ(e.target.value)}
      />
      <ul className="max-h-[50vh] divide-y overflow-y-auto rounded-lg border bg-background">
        {mine
          .filter((l) => plain(l.item).includes(plain(q)))
          .map((l) => (
            <li key={l.item_id}>
              <button
                type="button"
                className="flex min-h-12 w-full items-center justify-between gap-3 px-3 text-left"
                onClick={() => setOpen(l)}
              >
                <span className="min-w-0 flex-1">{l.item}</span>
                <b className="shrink-0">{amount(l)}</b>
                <span className="shrink-0 text-sm text-primary underline">Sửa</span>
              </button>
            </li>
          ))}
      </ul>
      {open && (
        <FixMine key={open.item_id} count={d.count.id} l={open} onClose={() => setOpen(null)} />
      )}
    </div>
  );
}

function FixMine({ count, l, onClose }: { count: string; l: MyLine; onClose: () => void }) {
  const text = (n: number) => String(n).replace(".", ",");
  const [qty, setQty] = useState(text(l.qty));
  const [sub, setSub] = useState(l.sub_unit ? text(l.sub) : "");
  /** null = none chosen yet; anything but the two buttons is typed. */
  const [reason, setReason] = useState<string | null>(null);
  const fn = useServerFn(fixCount);
  const value = readAmount(qty, sub);
  const state = entryState(l, { qty, sub });
  const same = value?.qty === l.qty && value.sub === l.sub;
  const typed = reason !== null && reason !== LATE_ORDER && reason !== MISCOUNT;
  const save = useSave(
    () => fn({ data: { count, item: l.item_id, reason: reason ?? "", ...value! } }),
    [STOCK],
    onClose,
    {
      doing: "Đang sửa…",
      done: () => `Đã sửa ${l.item}: ${amount({ ...l, ...value! })}`,
    },
  );
  const pick = (on: boolean, label: string, onClick: () => void) => (
    <Button
      type="button"
      variant={on ? "default" : "outline"}
      aria-pressed={on}
      className="min-h-12 px-2"
      onClick={onClick}
    >
      {label}
    </Button>
  );
  return (
    <Dialog open onOpenChange={(o) => !o && !save.pending && onClose()}>
      <DialogContent>
        <DialogTitle>Sửa {l.item}</DialogTitle>
        <DialogDescription>
          Gõ số đang còn bây giờ.
          {l.tare > 0 && ` Cân cả vỏ (vỏ ${num(l.tare)}), app tự trừ.`}
        </DialogDescription>
        <form
          className="space-y-4"
          onSubmit={(e) => {
            e.preventDefault();
            save.run(undefined);
          }}
        >
          <AmountFields item={l} qty={qty} sub={sub} onQty={setQty} onSub={setSub} />
          {state !== "ok" && <p className="text-sm text-amber-800">{entryHint(state, l)}</p>}
          <div className="space-y-2 text-sm">
            <p>Vì sao sửa?</p>
            <div className="grid grid-cols-2 gap-2">
              {pick(reason === LATE_ORDER, LATE_ORDER, () => setReason(LATE_ORDER))}
              {pick(reason === MISCOUNT, MISCOUNT, () => setReason(MISCOUNT))}
            </div>
            {typed ? (
              <Input
                aria-label="Lý do khác"
                placeholder="Ghi lý do"
                className="h-11"
                maxLength={500}
                value={reason}
                onChange={(e) => setReason(e.target.value)}
              />
            ) : (
              <button
                type="button"
                className="min-h-11 text-primary underline"
                onClick={() => setReason("")}
              >
                Lý do khác
              </button>
            )}
          </div>
          <OperationError error={save.error} />
          <Button
            className="min-h-12 w-full"
            disabled={save.pending || state !== "ok" || same || !reason?.trim()}
          >
            {save.pending ? "Đang sửa…" : "Lưu số mới"}
          </Button>
        </form>
      </DialogContent>
    </Dialog>
  );
}
