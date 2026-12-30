import { useState } from "react";
import { useServerFn } from "@tanstack/react-start";
import { OperationError } from "./OperationalUI";
import { AmountFields, readAmount, STOCK } from "./StockQuick";
import { useSave } from "./useSave";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import {
  amount,
  entryHint,
  entryState,
  notCounted,
  num,
  plain,
  type MissingLine,
  type MyLine,
  type StockDay,
} from "@/lib/stock";
import { fixCount } from "@/lib/stock.functions";

/** The numbers one sent oneself, first what was left blank: tap an item, type what is left, save; until Ra ca, no reason asked (SQL 78). */
export function MyCount({ d }: { d: StockDay }) {
  const [q, setQ] = useState("");
  const [open, setOpen] = useState<string | null>(null);
  const count = d.count;
  if (!count?.mine) return null;
  return (
    <div className="space-y-2">
      <Input
        aria-label="Tìm món cần sửa"
        placeholder="Gõ vài chữ để tìm món"
        className="h-11 bg-background"
        value={q}
        onChange={(e) => setQ(e.target.value)}
      />
      <ul className="max-h-[60vh] divide-y overflow-y-auto rounded-lg border bg-background">
        {[...notCounted(d), ...count.mine]
          .filter((l) => plain(l.item).includes(plain(q)))
          .map((l) => (
            <li key={l.item_id}>
              <button
                type="button"
                className="flex min-h-12 w-full items-center justify-between gap-3 px-3 text-left"
                aria-expanded={open === l.item_id}
                onClick={() => setOpen(open === l.item_id ? null : l.item_id)}
              >
                <span className="min-w-0 flex-1">{l.item}</span>
                {l.qty !== undefined ? (
                  <b className="shrink-0">{amount(l)}</b>
                ) : (
                  <span className="shrink-0 text-sm text-amber-800">Chưa kiểm</span>
                )}
                <span className="shrink-0 text-sm text-primary underline">
                  {open === l.item_id ? "Đóng" : l.qty !== undefined ? "Sửa" : "Điền"}
                </span>
              </button>
              {open === l.item_id && (
                <FixMine
                  count={count.id}
                  l={l}
                  decimals={d.items.find((i) => i.id === l.item_id)?.decimals}
                  onDone={() => setOpen(null)}
                />
              )}
            </li>
          ))}
      </ul>
    </div>
  );
}

function FixMine({
  count,
  l,
  decimals,
  onDone,
}: {
  count: string;
  l: MyLine | MissingLine;
  decimals: boolean | undefined;
  onDone: () => void;
}) {
  const text = (n: number) => String(n).replace(".", ",");
  const old = l.qty !== undefined ? l : null;
  const [qty, setQty] = useState(old ? text(old.qty) : "");
  const [sub, setSub] = useState(old?.sub_unit ? text(old.sub) : "");
  const fn = useServerFn(fixCount);
  const value = readAmount(qty, sub);
  const state = entryState({ ...l, decimals }, { qty, sub });
  const same = !!old && value?.qty === old.qty && value.sub === old.sub;
  const save = useSave(
    () => fn({ data: { count, item: l.item_id, reason: "", ...value! } }),
    [STOCK],
    onDone,
    {
      doing: "Đang lưu…",
      done: () => `${old ? "Đã sửa" : "Đã ghi"} ${l.item}: ${amount({ ...l, ...value! })}`,
    },
  );
  return (
    <form
      className="space-y-3 px-3 pb-3"
      onSubmit={(e) => {
        e.preventDefault();
        if (!save.pending && state === "ok" && !same) save.run(undefined);
      }}
    >
      <p className="text-sm text-muted-foreground">
        Gõ số đang còn bây giờ.
        {l.tare > 0 && ` Cân cả vỏ (vỏ ${num(l.tare)}), app tự trừ.`}
      </p>
      <AmountFields item={l} qty={qty} sub={sub} onQty={setQty} onSub={setSub} />
      {state !== "ok" && <p className="text-sm text-amber-800">{entryHint(state, l)}</p>}
      <OperationError error={save.error} />
      <Button className="min-h-12 w-full" disabled={save.pending || state !== "ok" || same}>
        {save.pending ? "Đang lưu…" : "Lưu"}
      </Button>
    </form>
  );
}
