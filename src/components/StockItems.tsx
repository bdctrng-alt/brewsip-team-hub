import { useState } from "react";
import { useServerFn } from "@tanstack/react-start";
import { OperationError } from "./OperationalUI";
import { CARD, FIELD, STOCK } from "./StockQuick";
import { useSave } from "./useSave";
import { Button } from "./ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";
import { Input } from "./ui/input";
import {
  byArea,
  num,
  parsePicks,
  parseQty,
  PICKS,
  TAPS,
  type Item,
  type ItemInput,
  type StockDay,
  type Tap,
} from "@/lib/stock";
import { saveStockItem } from "@/lib/stock.functions";

/** The list behind the buttons and the closing count. Partner, Owner and Quản lý change it themselves. */
export function StockItems({ store, d }: { store: string; d: StockDay }) {
  const [edit, setEdit] = useState<Item | "bought" | "made" | null>(null);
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
function describe(i: Item) {
  return [
    i.kind === "made" && `ghi theo ${i.batch_unit}`,
    i.shelf_hours && `dùng ${num(i.shelf_hours / 24)} ngày`,
    `đếm theo ${i.unit}${i.sub_unit ? ` + ${i.sub_unit}` : ""}`,
    i.count_every === "day" ? "mỗi tối" : "mỗi tuần",
    i.tare && `vỏ ${num(i.tare)}`,
    i.level_qty && `tối thiểu ${num(i.level_qty)}`,
    i.order_min && `mỗi lần đặt ít nhất ${num(i.order_min)}`,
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
    min: show(old?.order_min),
    supplier: old?.supplier ?? "",
    batch: old?.batch_unit ?? (made ? "mẻ" : ""),
    picks: (old?.picks ?? PICKS).join(", "),
    days: old?.shelf_hours ? show(Math.round((old.shelf_hours / 24) * 100) / 100) : "",
  });
  const [tap, setTap] = useState<Tap>(old?.tap ?? "one");
  const [every, setEvery] = useState<"day" | "week">(old?.count_every ?? (made ? "day" : "week"));
  const [active, setActive] = useState(old?.is_active ?? true);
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
    const [per, tare, level, min, days] = [f.sub_per_unit, f.tare, f.level, f.min, f.days].map(n);
    if (
      per === undefined ||
      tare === undefined ||
      level === undefined ||
      min === undefined ||
      days === undefined
    )
      return setWrong("Ô số chỉ gõ số, ví dụ 180 hoặc 2,5");
    if (!f.name.trim() || !f.unit.trim() || (made && !f.batch.trim()))
      return setWrong("Nhập tên món và đơn vị");
    const picks = made && tap === "pick" ? parsePicks(f.picks) : null;
    if (picks === undefined)
      return setWrong("Các số trên nút: gõ từ 1 đến 12 số, ví dụ 2, 4, 6, 8");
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
      tare: tare || null,
      count_every: every,
      level_qty: made ? null : level || null,
      supplier: made ? "" : f.supplier,
      order_min: made ? null : min || null,
      batch_unit: made ? f.batch : null,
      tap: made ? tap : null,
      picks,
      shelf_hours: made && days ? Math.max(0.5, Math.round(days * 240) / 10) : null,
      is_active: active,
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
          {text("name", made ? "Tên trên nút" : "Tên món")}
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
              {text("days", "Dùng được mấy ngày", "để trống nếu không cần nhắc")}
            </>
          )}
          <fieldset className="space-y-3 rounded-lg border p-3">
            <legend className="px-1 text-sm font-medium">Khi kiểm hàng cuối ngày</legend>
            <div className="grid grid-cols-2 gap-3">
              {text("unit", "Đếm theo", "hộp, chai, gói, g")}
              {text("sub_unit", "Phần lẻ theo", "g, cái, trống nếu không")}
            </div>
            {f.sub_unit.trim() &&
              text("sub_per_unit", `1 ${f.unit || "gói"} là bao nhiêu ${f.sub_unit}?`)}
            {text("tare", "Vỏ hộp nặng bao nhiêu g", "để trống nếu không phải cân")}
            <label className="block space-y-1 text-sm">
              <span>Kiểm khi nào</span>
              <select
                className={FIELD}
                value={every}
                onChange={(e) => setEvery(e.target.value as "day" | "week")}
              >
                <option value="day">Mỗi tối</option>
                <option value="week">Mỗi tuần một lần</option>
              </select>
            </label>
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
              <legend className="px-1 text-sm font-medium">Khi đặt hàng</legend>
              <div className="grid grid-cols-2 gap-3">
                {text("level", `Tồn tối thiểu (${f.unit || "đơn vị"})`, "ví dụ 15")}
                {text("min", `Mỗi lần đặt ít nhất (${f.unit || "đơn vị"})`, "ví dụ 10")}
              </div>
              {text("supplier", "Mua ở đâu", "Uy Vũ…", "stock-supplier")}
              <datalist id="stock-supplier">
                {[...new Set(items.map((i) => i.supplier).filter(Boolean))].map((x) => (
                  <option key={x} value={x} />
                ))}
              </datalist>
              <p className="text-xs text-muted-foreground">
                Còn ít hơn mức tối thiểu thì món hiện ở Cần đặt, kèm số nên đặt.
              </p>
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
