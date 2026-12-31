import { useState } from "react";
import { useServerFn } from "@tanstack/react-start";
import { OperationError } from "./OperationalUI";
import { CARD, FIELD, STOCK } from "./StockQuick";
import { useSave } from "./useSave";
import { Button } from "./ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";
import { Input } from "./ui/input";
import {
  asksPer,
  byArea,
  countBlocks,
  inParts,
  isMeasured,
  moved,
  mustWeigh,
  num,
  parsePicks,
  parseQty,
  PICKS,
  readRecipe,
  recipeUnits,
  TAPS,
  type Item,
  type ItemInput,
  type RecipeDraft,
  type StockDay,
  type Tap,
} from "@/lib/stock";
import { saveStockItem, sortStockItems } from "@/lib/stock.functions";

/** The list behind the buttons and the closing count. Partner, Owner and Quản lý change it themselves. */
export function StockItems({ store, d }: { store: string; d: StockDay }) {
  const [edit, setEdit] = useState<Item | "bought" | "made" | null>(null);
  const [sorting, setSorting] = useState(false);
  if (sorting) return <SortItems store={store} items={d.items} onClose={() => setSorting(false)} />;
  const made = d.items.filter((i) => i.kind === "made");
  const bought = d.items.filter((i) => i.kind === "bought");
  const row = (i: Item) => (
    <li key={i.id} className="flex items-center justify-between gap-3 py-2 text-sm">
      <span>
        <span className={`text-base ${i.is_active ? "" : "text-muted-foreground line-through"}`}>
          {i.name}
        </span>
        <span className="block text-muted-foreground">{describe(i)}</span>
      </span>
      <Button
        variant="outline"
        className="min-h-11"
        aria-label={`Sửa ${i.name}`}
        onClick={() => setEdit(i)}
      >
        Sửa
      </Button>
    </li>
  );
  return (
    <div className="space-y-4">
      <div className="flex flex-wrap gap-2">
        <Button className="min-h-11" onClick={() => setEdit("made")}>
          Thêm món tự làm
        </Button>
        <Button className="min-h-11" variant="outline" onClick={() => setEdit("bought")}>
          Thêm món mua về
        </Button>
        <Button className="min-h-11" variant="outline" onClick={() => setSorting(true)}>
          Sắp xếp thứ tự
        </Button>
      </div>
      <section className={CARD}>
        <h2 className="font-semibold">Món tự làm ({made.length})</h2>
        <ul className="divide-y">{made.map(row)}</ul>
      </section>
      {byArea(bought).map(([area, list]) => (
        <section key={area} className={CARD}>
          <h2 className="font-semibold">
            {area || "Chưa ghi chỗ để"} ({list.length})
          </h2>
          <ul className="divide-y">{list.map(row)}</ul>
        </section>
      ))}
      {edit && <ItemForm store={store} edit={edit} items={d.items} onClose={() => setEdit(null)} />}
    </div>
  );
}
/** The order staff see when they count. Nothing is saved until "Lưu thứ tự". */
function SortItems({
  store,
  items,
  onClose,
}: {
  store: string;
  items: Item[];
  onClose: () => void;
}) {
  const [blocks, setBlocks] = useState(() =>
    countBlocks(items.filter((i) => i.is_active && i.counted)),
  );
  const save = useSave(useServerFn(sortStockItems), [STOCK], onClose);
  const first = blocks[0]?.key === "weigh" ? 1 : 0; // the weighed block always comes first
  const arrows = (name: string, at: number, min: number, max: number, go: (to: number) => void) => (
    <span className="flex shrink-0 gap-1.5">
      {([-1, 1] as const).map((step) => (
        <Button
          key={step}
          variant="outline"
          className="size-11 text-lg"
          aria-label={`Đưa ${name} ${step < 0 ? "lên" : "xuống"}`}
          disabled={at + step < min || at + step > max}
          onClick={() => go(at + step)}
        >
          {step < 0 ? "↑" : "↓"}
        </Button>
      ))}
    </span>
  );
  return (
    <div className="space-y-4 pb-24">
      <p className="rounded-lg bg-muted p-3 text-sm">
        Đây là thứ tự nhân viên thấy khi kiểm hàng. Bấm mũi tên, hoặc chọn thẳng số thứ tự. Muốn
        chuyển món sang nhóm khác thì bấm Sửa ở món đó rồi đổi “Chỗ để” hoặc “Cách kiểm”.
      </p>
      {blocks.map((b, k) => (
        <section key={b.key} className={CARD} aria-label={b.title}>
          <div className="flex items-center justify-between gap-3">
            <h2 className="font-semibold">
              {b.title} ({b.list.length})
            </h2>
            {k >= first &&
              arrows(`nhóm ${b.title}`, k, first, blocks.length - 1, (to) =>
                setBlocks(moved(blocks, k, to)),
              )}
          </div>
          <ul className="divide-y">
            {b.list.map((i, n) => {
              const go = (to: number) =>
                setBlocks(
                  blocks.map((x) => (x.key === b.key ? { ...x, list: moved(x.list, n, to) } : x)),
                );
              return (
                <li key={i.id} className="flex items-center gap-3 py-2">
                  <select
                    className="h-11 w-16 shrink-0 rounded-md border bg-background px-2"
                    aria-label={`Thứ tự của ${i.name}`}
                    value={n}
                    onChange={(e) => go(Number(e.target.value))}
                  >
                    {b.list.map((x, at) => (
                      <option key={x.id} value={at}>
                        {at + 1}
                      </option>
                    ))}
                  </select>
                  <span className="min-w-0 flex-1">{i.name}</span>
                  {arrows(i.name, n, 0, b.list.length - 1, go)}
                </li>
              );
            })}
          </ul>
        </section>
      ))}
      <div className="sticky bottom-[var(--bottom-bar)] -mx-4 flex gap-2 border-t bg-background p-4">
        <Button
          className="h-12 flex-1"
          disabled={save.pending}
          onClick={() =>
            save.run({
              data: {
                store,
                items: [
                  ...blocks.flatMap((b) => b.list),
                  ...items.filter((i) => !i.is_active || !i.counted),
                ].map((i) => i.id),
              },
            })
          }
        >
          Lưu thứ tự
        </Button>
        <Button className="h-12" variant="outline" disabled={save.pending} onClick={onClose}>
          Bỏ
        </Button>
      </div>
      {save.error && <OperationError error={save.error} />}
    </div>
  );
}
function describe(i: Item) {
  return [
    i.kind === "made" && `ghi theo ${i.batch_unit}`,
    i.kind === "made" &&
      (i.recipe?.length ? `công thức ${i.recipe.length} nguyên liệu` : "chưa có công thức"),
    i.made_only && "chỉ dùng cho món tự làm",
    i.shelf_hours && `dùng ${num(i.shelf_hours / 24)} ngày`,
    i.counted ? `đếm theo ${i.unit}${i.sub_unit ? ` + ${i.sub_unit}` : ""}` : `ghi theo ${i.unit}`,
    !i.counted
      ? "không kiểm hàng"
      : mustWeigh(i)
        ? "phải cân"
        : inParts(i)
          ? "gõ được số lẻ"
          : "chỉ đếm số nguyên",
    i.tare && `vỏ ${num(i.tare)}`,
    i.counted && i.level_qty && `tối thiểu ${num(i.level_qty)}`,
    i.supplier && `mua ở ${i.supplier}`,
    i.sub_unit && !i.sub_per_unit && `chưa ghi 1 ${i.unit} mấy ${i.sub_unit}`,
  ]
    .filter(Boolean)
    .join(", ");
}

const show = (n: number | null | undefined) => (n ? String(n).replace(".", ",") : "");
function ItemForm({
  store,
  edit,
  items,
  onClose,
}: {
  store: string;
  edit: Item | "bought" | "made";
  items: Item[];
  onClose: () => void;
}) {
  const old = typeof edit === "string" ? null : edit;
  const kind = typeof edit === "string" ? edit : edit.kind;
  const made = kind === "made";
  const [id] = useState(() => old?.id ?? crypto.randomUUID());
  const [f, setF] = useState({
    name: old?.name ?? "",
    area: old?.area ?? "",
    unit: old?.unit ?? (made ? "g" : ""),
    sub_unit: old?.sub_unit ?? "",
    sub_per_unit: show(old?.sub_per_unit),
    tare: show(old?.tare),
    level: show(old?.level_qty),
    supplier: old?.supplier ?? "",
    batch: old?.batch_unit ?? (made ? "mẻ" : ""),
    picks: (old?.picks ?? PICKS).join(", "),
    days: old?.shelf_hours ? show(Math.round((old.shelf_hours / 24) * 100) / 100) : "",
  });
  const [tap, setTap] = useState<Tap>(old?.tap ?? "one");
  const [weigh, setWeigh] = useState(old ? mustWeigh(old) : made);
  const [parts, setParts] = useState(old ? inParts(old) : true);
  const [counted, setCounted] = useState(old?.counted ?? true);
  const [active, setActive] = useState(old?.is_active ?? true);
  const [recipe, setRecipe] = useState<RecipeDraft[]>(() =>
    (old?.recipe ?? []).map((r) => ({
      ...r,
      qty: show(r.qty),
      per: show(r.per),
      made_only: items.find((i) => i.id === r.item)?.made_only ?? false,
    })),
  );
  const [wrong, setWrong] = useState("");
  const fn = useServerFn(saveStockItem);
  const save = useSave((data: ItemInput) => fn({ data }), [STOCK], onClose);
  const text = (k: keyof typeof f, label: string, hint = "", list = "") => (
    <label className="block space-y-1 text-sm">
      <span>{label}</span>
      <Input
        className="h-11"
        placeholder={hint}
        list={list || undefined}
        value={f[k]}
        onChange={(e) => setF((x) => ({ ...x, [k]: e.target.value }))}
      />
    </label>
  );
  const submit = () => {
    const n = (s: string) => (s.trim() ? parseQty(s) : null);
    const [per, tare, level, days] = [f.sub_per_unit, f.tare, f.level, f.days].map(n);
    if (per === undefined || tare === undefined || level === undefined || days === undefined)
      return setWrong("Ô số chỉ gõ số, ví dụ 180 hoặc 2,5");
    if (!f.name.trim() || !f.unit.trim() || (made && !f.batch.trim()))
      return setWrong("Nhập tên món và đơn vị");
    if (counted && weigh && !isMeasured(f.sub_unit.trim() || f.unit))
      return setWrong("Món phải cân: gõ g, kg hoặc lít ở “Đếm theo” hoặc “Phần lẻ theo”");
    if (counted && !weigh && (isMeasured(f.unit) || isMeasured(f.sub_unit)))
      return setWrong("Món đếm: gõ hộp, chai, gói, không gõ g hay lít");
    const picks = made && tap === "pick" ? parsePicks(f.picks) : null;
    if (picks === undefined)
      return setWrong("Các số trên nút: gõ từ 1 đến 12 số, ví dụ 2, 4, 6, 8");
    const rows = readRecipe(recipe, items);
    if (typeof rows === "string") return setWrong(rows);
    setWrong("");
    const sub = f.sub_unit.trim() || null;
    save.run({
      id,
      store,
      name: f.name,
      kind,
      area: f.area,
      unit: f.unit,
      sub_unit: sub,
      sub_per_unit: sub ? per || null : null,
      tare: weigh ? tare || null : null,
      // Everything is counted every night (Owner 2026-12-25).
      count_every: "day",
      counted,
      decimals: parts && !sub,
      level_qty: made ? null : level || null,
      supplier: made ? "" : f.supplier,
      // Not asked any more; what was entered before stays.
      order_min: old?.order_min ?? null,
      batch_unit: made ? f.batch : null,
      tap: made ? tap : null,
      picks,
      shelf_hours: made && days ? Math.max(0.5, Math.round(days * 240) / 10) : null,
      is_active: active,
      ...(made && { recipe: rows }),
    });
  };
  return (
    <Dialog open onOpenChange={(o) => !o && !save.pending && onClose()}>
      <DialogContent className="max-h-[90vh] overflow-y-auto">
        <DialogTitle>
          {old ? `Sửa món: ${old.name}` : made ? "Thêm món tự làm" : "Thêm món mua về"}
        </DialogTitle>
        <DialogDescription>Các lần ghi cũ vẫn giữ nguyên.</DialogDescription>
        <form
          className="space-y-4"
          onSubmit={(e) => {
            e.preventDefault();
            submit();
          }}
        >
          {text("name", "Tên món")}
          {made && (
            <>
              {text("batch", "Ghi theo", "mẻ, âu, phin, g, lít…", "stock-batch")}
              <datalist id="stock-batch">
                {["mẻ", "âu", "phin", "g", "lít"].map((x) => (
                  <option key={x} value={x} />
                ))}
              </datalist>
              <label className="block space-y-1 text-sm">
                <span>Khi nhân viên chạm nút</span>
                <select
                  className={FIELD}
                  value={tap}
                  onChange={(e) => setTap(e.target.value as Tap)}
                >
                  {Object.entries(TAPS).map(([k, v]) => (
                    <option key={k} value={k}>
                      {v}
                      {k === "one" ? ` ${f.batch}` : ""}
                    </option>
                  ))}
                </select>
              </label>
              {tap === "pick" && (
                <>
                  {text("picks", "Các số hiện trên nút", "ví dụ 2, 4, 6, 8")}
                  <p className="text-xs text-muted-foreground">
                    Nhân viên luôn có thêm nút Số khác để gõ số không có sẵn.
                  </p>
                </>
              )}
              {text(
                "days",
                "Nhắc hết hạn sau mấy ngày (không bắt buộc)",
                "để trống thì không nhắc",
              )}
              <Recipe batch={f.batch.trim() || "mẻ"} rows={recipe} items={items} set={setRecipe} />
            </>
          )}
          <fieldset className="space-y-3 rounded-lg border p-3">
            <legend className="px-1 text-sm font-medium">Khi kiểm hàng cuối ngày</legend>
            <label className="block space-y-1 text-sm">
              <span>Cách kiểm</span>
              <select
                className={FIELD}
                value={!counted ? "none" : weigh ? "weigh" : parts ? "parts" : "count"}
                onChange={(e) => {
                  setCounted(e.target.value !== "none");
                  if (e.target.value === "none") return;
                  const on = e.target.value === "weigh";
                  setWeigh(on);
                  setParts(e.target.value === "parts");
                  setF((x) => ({
                    ...x,
                    unit: !on && isMeasured(x.unit) ? "" : x.unit,
                    sub_unit: on
                      ? x.sub_unit || (x.unit && !isMeasured(x.unit) ? "g" : "")
                      : e.target.value === "parts" || isMeasured(x.sub_unit)
                        ? ""
                        : x.sub_unit,
                  }));
                }}
              >
                <option value="parts">Đếm, gõ được số lẻ (1,5)</option>
                <option value="count">Chỉ đếm số nguyên</option>
                <option value="weigh">Phải cân</option>
                <option value="none">Không cần kiểm hàng</option>
              </select>
            </label>
            {!counted && (
              <p className="text-xs text-muted-foreground">
                Nhân viên không thấy món này khi kiểm hàng. Vẫn ghi được{" "}
                {made ? "khi làm" : "khi nhập hàng"}, đổ bỏ và chuyển quán. App không biết còn bao
                nhiêu nên không báo sắp hết.
              </p>
            )}
            <div className="grid grid-cols-2 gap-3">
              {text(
                "unit",
                counted ? "Đếm theo" : "Đơn vị",
                counted && weigh ? "gói, hộp hoặc g" : "hộp, chai, gói",
              )}
              {counted &&
                (weigh || !parts) &&
                text(
                  "sub_unit",
                  "Phần lẻ theo",
                  weigh ? "g, trống nếu không" : "cái, trống nếu không",
                )}
            </div>
            {counted &&
              f.sub_unit.trim() &&
              text("sub_per_unit", `1 ${f.unit || "gói"} là bao nhiêu ${f.sub_unit}?`)}
            {counted &&
              weigh &&
              text("tare", "Vỏ hộp nặng bao nhiêu g", "để trống nếu không phải cân")}
            {text(
              "area",
              "Chỗ để (gom món khi đi kiểm, trống cũng được)",
              "Tủ mát, Quầy pha…",
              "stock-area",
            )}
            <datalist id="stock-area">
              {[...new Set(items.map((i) => i.area).filter(Boolean))].map((x) => (
                <option key={x} value={x} />
              ))}
            </datalist>
          </fieldset>
          {!made && (
            <fieldset className="space-y-3 rounded-lg border p-3">
              <legend className="px-1 text-sm font-medium">Khi mua hàng</legend>
              {counted && text("level", `Tồn tối thiểu (${f.unit || "đơn vị"})`, "ví dụ 15")}
              {text("supplier", "Mua ở đâu", "Uy Vũ…", "stock-supplier")}
              <datalist id="stock-supplier">
                {[...new Set(items.map((i) => i.supplier).filter(Boolean))].map((x) => (
                  <option key={x} value={x} />
                ))}
              </datalist>
              {counted && (
                <p className="text-xs text-muted-foreground">
                  Còn ít hơn mức tối thiểu thì món hiện ở Xem kho, khung Sắp hết. Để trống thì chỉ
                  báo khi đã hết.
                </p>
              )}
            </fieldset>
          )}
          <label className="flex min-h-11 items-center gap-3 text-sm">
            <input
              type="checkbox"
              className="size-5"
              checked={active}
              onChange={(e) => setActive(e.target.checked)}
            />
            Đang dùng món này
          </label>
          <OperationError error={wrong || save.error} />
          <Button className="min-h-12 w-full" disabled={save.pending}>
            {save.pending ? "Đang lưu…" : "Lưu"}
          </Button>
        </form>
      </DialogContent>
    </Dialog>
  );
}
/** What goes into one batch. Only for the comparison at Xem kho; staff never see it. */
function Recipe({
  batch,
  rows,
  items,
  set,
}: {
  batch: string;
  rows: RecipeDraft[];
  items: Item[];
  set: (rows: RecipeDraft[]) => void;
}) {
  const bought = items.filter((i) => i.kind === "bought");
  const change = (n: number, x: Partial<RecipeDraft>) =>
    set(rows.map((r, k) => (k === n ? { ...r, ...x } : r)));
  return (
    <fieldset className="space-y-3 rounded-lg border p-3">
      <legend className="px-1 text-sm font-medium">Công thức cho 1 {batch}</legend>
      <p className="text-xs text-muted-foreground">
        Để trống cũng được. Nhân viên và trưởng ca không thấy phần này.
      </p>
      {rows.map((r, n) => {
        const i = items.find((x) => x.id === r.item);
        const name = i?.name ?? `dòng ${n + 1}`;
        return (
          <div key={n} className="space-y-2 rounded-md bg-muted/50 p-3">
            <div className="flex gap-2">
              <select
                className={`${FIELD} min-w-0 flex-1`}
                aria-label={`Nguyên liệu ${n + 1}`}
                value={r.item}
                onChange={(e) => {
                  const to = bought.find((x) => x.id === e.target.value);
                  change(n, {
                    item: e.target.value,
                    unit: to ? recipeUnits(to)[0]! : "g",
                    per: "",
                    made_only: to?.made_only ?? false,
                  });
                }}
              >
                <option value="">Chọn nguyên liệu</option>
                {bought
                  .filter(
                    (x) =>
                      x.id === r.item ||
                      (x.is_active && !rows.some((other) => other.item === x.id)),
                  )
                  .map((x) => (
                    <option key={x.id} value={x.id}>
                      {x.name}
                    </option>
                  ))}
              </select>
              <Button
                type="button"
                variant="ghost"
                className="h-11 shrink-0 px-3"
                aria-label={`Bỏ ${name}`}
                onClick={() => set(rows.filter((_, k) => k !== n))}
              >
                Bỏ
              </Button>
            </div>
            {i && (
              <>
                <div className="grid grid-cols-2 gap-2">
                  <Input
                    className="h-11 bg-background"
                    inputMode="decimal"
                    placeholder="Lượng"
                    aria-label={`Lượng ${name}`}
                    value={r.qty}
                    onChange={(e) => change(n, { qty: e.target.value })}
                  />
                  <select
                    className={FIELD}
                    aria-label={`Đơn vị ${name}`}
                    value={r.unit}
                    onChange={(e) => change(n, { unit: e.target.value, per: "" })}
                  >
                    {[...new Set([...recipeUnits(i), r.unit])].map((u) => (
                      <option key={u}>{u}</option>
                    ))}
                  </select>
                </div>
                {asksPer(i, r.unit) && (
                  <label className="block space-y-1 text-sm">
                    <span>
                      1 {i.unit} là bao nhiêu {r.unit}?
                    </span>
                    <Input
                      className="h-11 bg-background"
                      inputMode="decimal"
                      value={r.per}
                      onChange={(e) => change(n, { per: e.target.value })}
                    />
                  </label>
                )}
                <label className="flex min-h-11 items-center gap-3 text-sm">
                  <input
                    type="checkbox"
                    className="size-5 shrink-0"
                    checked={r.made_only}
                    onChange={(e) => change(n, { made_only: e.target.checked })}
                  />
                  Chỉ dùng cho món tự làm, không pha vào món bán
                </label>
              </>
            )}
          </div>
        );
      })}
      <Button
        type="button"
        variant="outline"
        className="min-h-11 w-full"
        disabled={rows.length >= 30}
        onClick={() => set([...rows, { item: "", qty: "", unit: "g", per: "", made_only: false }])}
      >
        Thêm nguyên liệu
      </Button>
      {rows.length > 0 && (
        <p className="text-xs text-muted-foreground">
          Sau khi kiểm hàng, Xem kho so công thức với lượng hụt thật. App chỉ báo lệch với nguyên
          liệu có tích “Chỉ dùng cho món tự làm”.
        </p>
      )}
    </fieldset>
  );
}
