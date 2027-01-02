import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useAuth } from "./AuthProvider";
import { LoadError } from "./LoadError";
import { OperationError } from "./OperationalUI";
import { ItemForm } from "./StockItems";
import { CARD, STOCK } from "./StockQuick";
import { useSave } from "./useSave";
import { Button } from "./ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";
import { num, type ChainAt, type StockChain as Chain } from "@/lib/stock";
import { getStockChain, setStockChain } from "@/lib/stock.functions";

const NOTE =
  "Danh sách món của cả chuỗi. Tích ô để đưa món vào quán, bỏ tích để tắt món ở quán đó (lịch sử vẫn giữ). Sửa tên, đơn vị hay mức tối thiểu: chọn một quán rồi vào Danh sách món.";

const unitLine = (i: Chain["items"][number]) =>
  i.kind === "made"
    ? `tự làm, ghi theo ${i.batch_unit}`
    : `đếm theo ${i.unit}${i.sub_unit ? ` + ${i.sub_unit}` : ""}`;
/** What one store does with the item, in a few words. */
function atLine(a: ChainAt | undefined) {
  if (!a) return "chưa có";
  if (!a.is_active) return "đã tắt";
  return [a.counted ? "kiểm" : "không kiểm", a.level_qty && `tối thiểu ${num(a.level_qty)}`]
    .filter(Boolean)
    .join(", ");
}

/** The Owner's Danh sách món of every store at once (SQL 130): no store to pick first. */
export function StockChain() {
  const { access } = useAuth();
  const fetch = useServerFn(getStockChain);
  const q = useQuery({
    queryKey: [STOCK, access?.userId, "chain"],
    queryFn: () => fetch(),
    enabled: !!access?.owner,
  });
  const set = useSave(useServerFn(setStockChain), [STOCK]);
  const [kind, setKind] = useState<"bought" | "made" | null>(null);
  const [stores, setStores] = useState<string[] | null>(null);
  if (q.error) return <LoadError text={q.error.message} onRetry={() => void q.refetch()} />;
  const c: Chain | undefined = q.data;
  if (!c) return <p role="status">Đang tải…</p>;
  const areas = [...new Set(c.items.map((i) => i.area ?? ""))];
  const close = () => {
    setKind(null);
    setStores(null);
  };
  return (
    <div className="max-w-2xl space-y-4">
      <h2 className="text-lg font-semibold">Danh sách món của cả chuỗi</h2>
      <p className="rounded-lg bg-muted p-3 text-sm">{NOTE}</p>
      <div className="flex flex-wrap gap-2">
        <Button className="min-h-11" onClick={() => setKind("made")}>
          Thêm món tự làm
        </Button>
        <Button className="min-h-11" variant="outline" onClick={() => setKind("bought")}>
          Thêm món mua về
        </Button>
      </div>
      <OperationError error={set.error} />
      {areas.map((area) => (
        <section key={area} className={CARD}>
          <h3 className="font-semibold">{area || "Chưa ghi chỗ để"}</h3>
          <ul className="divide-y">
            {c.items
              .filter((i) => (i.area ?? "") === area)
              .map((i) => (
                <li key={i.id} className="space-y-1 py-2 text-sm">
                  <span className="block text-base">{i.name}</span>
                  <span className="block text-muted-foreground">{unitLine(i)}</span>
                  {c.stores.map((s) => (
                    <label key={s.id} className="flex min-h-11 items-center gap-3">
                      <input
                        type="checkbox"
                        className="size-5 shrink-0"
                        aria-label={`${i.name} có ở ${s.name}`}
                        disabled={set.pending}
                        checked={!!i.at[s.id]?.is_active}
                        onChange={(e) =>
                          set.run({ data: { item: i.id, store: s.id, on: e.target.checked } })
                        }
                      />
                      <span>
                        {s.name}: {atLine(i.at[s.id])}
                      </span>
                    </label>
                  ))}
                </li>
              ))}
          </ul>
        </section>
      ))}
      {kind && !stores && (
        <PickStores
          all={c.stores}
          onPick={setStores}
          onClose={close}
          title={kind === "made" ? "Thêm món tự làm" : "Thêm món mua về"}
        />
      )}
      {kind && stores && stores.length > 0 && (
        <ItemForm
          store={stores[0]!}
          also={stores.slice(1)}
          edit={kind}
          items={[]}
          shared={[]}
          onClose={close}
        />
      )}
    </div>
  );
}

/** Which stores get the new item; all of them to start with. */
function PickStores({
  all,
  title,
  onPick,
  onClose,
}: {
  all: Chain["stores"];
  title: string;
  onPick: (ids: string[]) => void;
  onClose: () => void;
}) {
  const [on, setOn] = useState(() => all.map((s) => s.id));
  return (
    <Dialog open onOpenChange={(o) => !o && onClose()}>
      <DialogContent>
        <DialogTitle>{title}</DialogTitle>
        <DialogDescription>Món mới có ở quán nào?</DialogDescription>
        {all.map((s) => (
          <label key={s.id} className="flex min-h-11 items-center gap-3 text-sm">
            <input
              type="checkbox"
              className="size-5"
              checked={on.includes(s.id)}
              onChange={(e) =>
                setOn((x) => (e.target.checked ? [...x, s.id] : x.filter((y) => y !== s.id)))
              }
            />
            {s.name}
          </label>
        ))}
        <Button
          className="min-h-12 w-full"
          disabled={on.length === 0}
          onClick={() => onPick(all.map((s) => s.id).filter((id) => on.includes(id)))}
        >
          Tiếp
        </Button>
      </DialogContent>
    </Dialog>
  );
}
