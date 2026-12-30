import { useState } from "react";
import { CARD } from "./StockQuick";
import { Button } from "./ui/button";
import { dm, hm } from "@/lib/checklist";
import {
  countCsv,
  netAmount,
  num,
  numTyped,
  pieces,
  type Line,
  type MissingLine,
  type StockReport,
} from "@/lib/stock";

type Fix = (l: Line | MissingLine, count: string) => void;

/** How many items a part shows before "Xem cả". */
const SHORT = 10;

/** What the closing count found on the shelves: one plain list. What was used is another card. */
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
  const [all, setAll] = useState(false);
  const [blanks, setBlanks] = useState(false);
  const missing = r.missing ?? [];
  const id = r.count_id;
  const last = r.last_count;
  const title = "Kiểm hàng: còn lại";
  if (!id)
    return (
      <section className={CARD} aria-label={title} data-plain>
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
  const list = all ? r.lines : r.lines.slice(0, SHORT);
  const download = () => {
    const url = URL.createObjectURL(new Blob([countCsv(r)], { type: "text/csv;charset=utf-8" }));
    const a = document.createElement("a");
    a.href = url;
    a.download = `kiem-hang-${r.date}.csv`;
    a.click();
    URL.revokeObjectURL(url);
  };
  return (
    <section className={CARD} aria-label={title} data-plain>
      <h2 className="text-lg font-semibold">{title}</h2>
      <p className="text-sm text-muted-foreground">
        {r.counted_by} kiểm lúc {hm(r.counted_at!)}, {r.lines.length}
        {missing.length > 0 && `/${r.lines.length + missing.length}`} món. Bấm vào món để sửa số.
      </p>
      <ul className="mt-2 divide-y">
        {list.map((l) => {
          const out = l.qty + l.sub === 0;
          const whole = pieces(l, l.total);
          const left = whole === null ? netAmount(l) : `${num(whole)} ${l.sub_unit}`;
          return (
            <li key={l.item_id}>
              <button
                type="button"
                className="flex min-h-11 w-full items-center justify-between gap-3 py-1.5 text-left"
                aria-label={`Sửa ${l.item}, còn ${left}`}
                onClick={() => onFix(l, id)}
              >
                <span className="min-w-0">
                  {l.item}
                  {!out && whole !== null && l.qty > 0 && (
                    <span className="block text-sm text-muted-foreground">{netAmount(l)}</span>
                  )}
                </span>
                <b className={`shrink-0 text-right text-lg ${out ? "text-red-700" : ""}`}>
                  {out ? "Hết" : left}
                </b>
              </button>
            </li>
          );
        })}
      </ul>
      {blanks && missing.length > 0 && (
        <>
          <h3 className="mt-4 font-semibold">Chưa kiểm ({missing.length} món)</h3>
          <ul className="divide-y">
            {missing.map((l) => (
              <li key={l.item_id}>
                <button
                  type="button"
                  className="flex min-h-11 w-full items-center justify-between gap-3 py-1.5 text-left"
                  aria-label={`Điền ${l.item}`}
                  onClick={() => onFix(l, id)}
                >
                  <span className="min-w-0">{l.item}</span>
                  <span className="shrink-0 text-sm text-amber-800">Chưa kiểm</span>
                </button>
              </li>
            ))}
          </ul>
        </>
      )}
      <div className="mt-3 flex flex-wrap gap-2">
        {missing.length > 0 && !blanks && (
          <Button
            variant="outline"
            className="min-h-11 text-amber-800"
            onClick={() => setBlanks(true)}
          >
            Xem {missing.length} món chưa kiểm
          </Button>
        )}
        {r.lines.length > list.length && (
          <Button variant="outline" className="min-h-11" onClick={() => setAll(true)}>
            Xem cả {r.lines.length} món
          </Button>
        )}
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

/** 0.05 is what still shows as 0,1; of cups even a single one shows. */
export const usedLines = (r: StockReport) =>
  r.lines.filter((l) => (pieces(l, l.used) ?? (l.used ?? 0) / 0.05) >= 1);

/** What is gone since the count before: amounts only, nothing is judged, as the app does not know the cups sold (Owner 2026-12-25). */
export function CountUsed({ r, today }: { r: StockReport; today: boolean }) {
  const [all, setAll] = useState(false);
  const title = "Nguyên liệu đã dùng";
  const lines = usedLines(r);
  const shown = all ? lines : lines.slice(0, SHORT);
  // Loose grams were counted, but nobody said how many make one pack.
  const unset = r.lines.filter((l) => l.total === null);
  const missing = [...new Set(unset.map((l) => `1 ${l.unit} bằng bao nhiêu ${l.sub_unit}`))];
  // Items left blank some evening run over more days than the others.
  const spans = new Set(lines.map((l) => l.days ?? 1));
  const days = spans.size === 1 ? [...spans][0]! : 1;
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
    <section className={CARD} aria-label={title} data-plain>
      <h2 className="text-lg font-semibold">{title}</h2>
      {text && <p className="text-sm text-muted-foreground">{text}</p>}
      <ul className="mt-2 divide-y">
        {shown.map((l) => (
          <li key={l.item_id} className="flex min-h-11 items-center justify-between gap-3 py-1.5">
            <span className="min-w-0">
              {l.item}
              {spans.size > 1 && (l.days ?? 1) > 1 && (
                <span className="block text-sm text-muted-foreground">trong {l.days} ngày</span>
              )}
            </span>
            <b className="shrink-0 text-lg">
              {(l.sub_unit ? num : numTyped)(pieces(l, l.used) ?? l.used!)}{" "}
              {pieces(l, l.used) === null ? l.unit : l.sub_unit}
            </b>
          </li>
        ))}
      </ul>
      {lines.length > shown.length && (
        <Button variant="outline" className="mt-2 min-h-11" onClick={() => setAll(true)}>
          Xem cả {lines.length} món
        </Button>
      )}
      {unset.length > 0 && (
        <p className="mt-2 text-sm text-muted-foreground">
          Chưa tính được {unset.map((l) => l.item).join(", ")}. Vào Danh sách món, bấm vào món rồi
          điền {missing.join(", ")}.
        </p>
      )}
    </section>
  );
}
