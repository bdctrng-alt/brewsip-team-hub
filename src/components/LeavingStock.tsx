import { useState } from "react";
import { Link } from "@tanstack/react-router";
import { MissedCount } from "./StockCount";
import { MyCount } from "./StockMyCount";
import { StockQuick, useStockDay, type Part } from "./StockQuick";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { hm } from "@/lib/checklist";
import { shiftNotes } from "@/lib/stock";

const ROWS: { part: Part; title: string }[] = [
  { part: "in", title: "Nhập hàng" },
  { part: "make", title: "Đã làm" },
  { part: "out", title: "Xuất hàng" },
];
const BUSY = "Khách đông";

/**
 * At Ra ca: what the shift wrote down in Kho hàng, and the same buttons on the spot for what is missing
 * (SQL 73, drawing agreed with the Owner 2026-12-25). Leaving this page would lose the scanned code.
 */
export function LeavingStock({
  store,
  since,
  countFirst,
  noCount,
  onNoCount,
}: {
  store: string;
  /** Vào ca. */
  since: string;
  countFirst: boolean;
  /** Why the closing count is skipped; null = not chosen. */
  noCount: string | null;
  onNoCount: (v: string | null) => void;
}) {
  const q = useStockDay(store);
  const [open, setOpen] = useState<Part | "count" | null>(null);
  const d = q.data;
  const notes = d && shiftNotes(d, since);
  return (
    <section aria-label="Kho hàng trước khi ra ca" className="mb-4 space-y-3">
      <h3 className="font-semibold">Trong ca còn gì chưa ghi không?</h3>
      {/* Never in the way of Ra ca: without the list, the button below still works. */}
      {q.error && <p className="text-sm text-muted-foreground">Chưa tải được Kho hàng.</p>}
      {d &&
        ROWS.map(({ part, title }) => (
          <div key={part} className="rounded-xl border p-3">
            <div className="flex items-center gap-3">
              <span className="min-w-0 flex-1">
                <b className="block">{title}</b>
                <span className="block text-sm text-muted-foreground">
                  {notes?.[part] || "chưa ghi gì"}
                </span>
              </span>
              <Button
                variant="outline"
                className="min-h-11 shrink-0 text-primary"
                aria-expanded={open === part}
                aria-label={`${open === part ? "Đóng" : "Ghi thêm"} ${title}`}
                onClick={() => setOpen(open === part ? null : part)}
              >
                {open === part ? "Đóng" : "Ghi thêm"}
              </Button>
            </div>
            {open === part && (
              <div className="mt-3 border-t pt-3">
                <StockQuick store={store} d={d} part={part} compact />
              </div>
            )}
          </div>
        ))}
      {d?.count?.mine && (
        <div className="rounded-xl border p-3">
          <div className="flex items-center gap-3">
            <span className="min-w-0 flex-1">
              <b className="block">Kiểm hàng</b>
              <span className="block text-sm text-muted-foreground">
                Bạn đã gửi lúc {hm(d.count.at)}. Vừa bán thêm thì sửa lại số.
              </span>
            </span>
            <Button
              variant="outline"
              className="min-h-11 shrink-0 text-primary"
              aria-expanded={open === "count"}
              onClick={() => setOpen(open === "count" ? null : "count")}
            >
              {open === "count" ? "Đóng" : "Sửa kiểm hàng"}
            </Button>
          </div>
          {open === "count" && (
            <div className="mt-3 border-t pt-3">
              <MyCount d={d} />
            </div>
          )}
        </div>
      )}
      {countFirst && (
        <div className="space-y-3 rounded-xl border border-amber-300 bg-amber-50 p-3 text-sm text-amber-950">
          <p>
            <b className="block text-base">Tối nay chưa kiểm hàng</b>
            Bạn là người ra ca cuối cùng.
          </p>
          <Button
            asChild
            variant="outline"
            className="h-auto min-h-12 w-full whitespace-normal text-foreground"
          >
            <Link to="/kho" search={{ tab: "kiem-hang" }}>
              Kiểm ngay, xong quét lại mã để Ra ca
            </Link>
          </Button>
          <p>Không kịp kiểm thì chọn lý do:</p>
          <div className="grid grid-cols-2 gap-2">
            <Button
              variant={noCount === BUSY ? "default" : "outline"}
              aria-pressed={noCount === BUSY}
              className={`min-h-11 ${noCount === BUSY ? "" : "text-foreground"}`}
              onClick={() => onNoCount(BUSY)}
            >
              {BUSY}
            </Button>
            <Button
              variant={noCount !== null && noCount !== BUSY ? "default" : "outline"}
              aria-pressed={noCount !== null && noCount !== BUSY}
              className={`min-h-11 ${noCount !== null && noCount !== BUSY ? "" : "text-foreground"}`}
              onClick={() => (noCount === null || noCount === BUSY ? onNoCount("") : undefined)}
            >
              Lý do khác
            </Button>
          </div>
          {noCount !== null && noCount !== BUSY && (
            <Input
              aria-label="Vì sao chưa kiểm hàng?"
              placeholder="Vì sao chưa kiểm được?"
              className="h-11 bg-background text-foreground"
              maxLength={500}
              value={noCount}
              onChange={(e) => onNoCount(e.target.value)}
            />
          )}
        </div>
      )}
    </section>
  );
}

/** After Vào ca in the morning: last night's count is missing. */
export function MissedCountAfterIn({ store }: { store: string }) {
  const { data } = useStockDay(store);
  return data ? (
    <div className="mt-3">
      <MissedCount d={data} link />
    </div>
  ) : null;
}
