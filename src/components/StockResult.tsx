import { useState } from "react";
import { CARD } from "./StockQuick";
import { Button } from "./ui/button";
import { dm, hm } from "@/lib/checklist";
import {
  byArea,
  countCsv,
  needsAsking,
  netAmount,
  num,
  recipeText,
  type Line,
  type StockReport,
} from "@/lib/stock";

type Fix = (l: Line, count: string) => void;

/** What the closing count found on the shelves, one place of the shop at a time. What was used is another card. */
export function CountLeft({
  r,
  today,
  onFix,
  onReopen,
  onDate,
}: {
  r: StockReport;
  today: boolean;
  onFix: Fix;
  onReopen: (count: string) => void;
  onDate: (d: string) => void;
}) {
  const [picked, setPicked] = useState<string | null>(null);
  const id = r.count_id;
  const last = r.last_count;
  const title = "Kiểm hàng: còn lại";
  if (!id)
    return (
      <section className={CARD} aria-label={title}>
        <h2 className="mb-1 text-lg font-semibold">{title}</h2>
        <p className="text-sm text-muted-foreground">
          {today ? "Hôm nay chưa ai kiểm hàng." : "Ngày này không có kiểm hàng."}
        </p>
        {today && last && (
          <Button variant="outline" className="mt-2 min-h-11" onClick={() => onDate(last.date)}>
            Xem ngày {dm(last.date)}
          </Button>
        )}
      </section>
    );
  const areas = byArea(r.lines);
  const [area, list] = areas.find(([a]) => a === picked) ?? areas[0] ?? ["", []];
  const download = () => {
    const url = URL.createObjectURL(new Blob([countCsv(r)], { type: "text/csv;charset=utf-8" }));
    const a = document.createElement("a");
    a.href = url;
    a.download = `kiem-hang-${r.date}.csv`;
    a.click();
    URL.revokeObjectURL(url);
  };
  return (
    <section className={CARD} aria-label={title}>
      <h2 className="text-lg font-semibold">{title}</h2>
      <p className="text-sm text-muted-foreground">
        {r.counted_by} kiểm lúc {hm(r.counted_at!)}, {r.lines.length} món. Bấm vào món để sửa số.
      </p>
      {areas.length > 1 && (
        <div className="mt-3 grid grid-cols-2 gap-2" role="group" aria-label="Xem chỗ nào">
          {areas.map(([a, l]) => (
            <Button
              key={a}
              variant="outline"
              aria-pressed={a === area}
              className={`h-11 px-2 ${a === area ? "border-2 border-primary font-semibold text-primary" : ""}`}
              onClick={() => setPicked(a)}
            >
              {a || "Khác"} ({l.length})
            </Button>
          ))}
        </div>
      )}
      <ul className="mt-2 divide-y">
        {list.map((l) => {
          const out = l.qty + l.sub === 0;
          return (
            <li key={l.item_id}>
              <button
                type="button"
                className="flex min-h-12 w-full items-center justify-between gap-3 py-2 text-left"
                aria-label={`Sửa ${l.item}, còn ${netAmount(l)}`}
                onClick={() => onFix(l, id)}
              >
                <span className="min-w-0">{l.item}</span>
                <b className={`shrink-0 text-right text-lg ${out ? "text-red-700" : ""}`}>
                  {out ? "Hết" : netAmount(l)}
                </b>
              </button>
            </li>
          );
        })}
      </ul>
      <div className="mt-3 flex flex-wrap gap-2">
        <Button variant="outline" className="min-h-11" onClick={download}>
          Tải file Excel
        </Button>
        {today && (
          <Button variant="outline" className="min-h-11" onClick={() => onReopen(id)}>
            Cho kiểm lại
          </Button>
        )}
      </div>
    </section>
  );
}

const oddText = (l: Line) =>
  l.odd === "more"
    ? `Nhiều hơn số có thể có ${num(-(l.used ?? 0))} ${l.unit}, chắc quên ghi nhập hàng`
    : l.odd === "much"
      ? `Mọi khi khoảng ${num(l.usual ?? 0)} ${l.unit}`
      : "";

/** What is gone since the count before: the odd ones first, then the rest that was used at all. */
export function CountUsed({ r, today }: { r: StockReport; today: boolean }) {
  const [all, setAll] = useState(false);
  const title = "Nguyên liệu đã dùng";
  const ask = r.lines.filter(needsAsking);
  const used = r.lines.filter((l) => !needsAsking(l) && ((l.used ?? 0) > 0 || recipeText(l)));
  const lines = [...ask, ...used];
  const shown = all ? lines : lines.slice(0, Math.max(ask.length, 6));
  // Loose grams were counted, but nobody said how many make one pack.
  const unset = r.lines.filter((l) => l.total === null);
  const days = Math.max(1, ...lines.map((l) => l.days ?? 1));
  const text = !r.count_id
    ? today
      ? "Có số sau khi ca tối kiểm hàng."
      : "Ngày này không có kiểm hàng."
    : r.lines.every((l) => l.used === null)
      ? "Đây là lần kiểm đầu tiên nên chưa có gì để so. Từ lần kiểm sau mới tính được số đã dùng."
      : lines.length
        ? days > 1
          ? `Tính từ lần kiểm trước, ${days} ngày.`
          : ""
        : "Không món nào vơi đi so với lần kiểm trước.";
  return (
    <section className={CARD} aria-label={title}>
      <h2 className="text-lg font-semibold">{title}</h2>
      {text && <p className="text-sm text-muted-foreground">{text}</p>}
      {ask.length > 0 && (
        <p className="text-sm font-medium text-red-700">{ask.length} món có số lạ, nên hỏi lại.</p>
      )}
      <ul className="divide-y">
        {shown.map((l) => {
          const recipe = recipeText(l);
          return (
            <li key={l.item_id} className="py-2">
              <span className="flex items-center justify-between gap-3">
                <span className="min-w-0">{l.item}</span>
                {l.used !== null && l.used >= 0 && (
                  <b className={`shrink-0 text-lg ${l.odd ? "text-red-700" : ""}`}>
                    {num(l.used)} {l.unit}
                  </b>
                )}
              </span>
              {oddText(l) && <span className="block text-sm text-red-700">{oddText(l)}</span>}
              {recipe && (
                <span
                  className={`block text-sm ${recipe.off ? "text-red-700" : "text-muted-foreground"}`}
                >
                  {recipe.text}
                </span>
              )}
            </li>
          );
        })}
      </ul>
      {lines.length > shown.length && (
        <Button variant="outline" className="mt-2 min-h-11" onClick={() => setAll(true)}>
          Xem cả {lines.length} món
        </Button>
      )}
      {unset.length > 0 && (
        <p className="mt-2 text-sm text-muted-foreground">
          Chưa tính được {unset.map((l) => l.item).join(", ")}. Vào Danh sách món, bấm vào món rồi
          điền 1 {unset[0]!.unit} bằng bao nhiêu {unset[0]!.sub_unit}.
        </p>
      )}
    </section>
  );
}
