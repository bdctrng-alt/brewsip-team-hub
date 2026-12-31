import { useState } from "react";
import { ChevronDown, ChevronLeft, ChevronRight } from "lucide-react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useAuth } from "./AuthProvider";
import { LoadError } from "./LoadError";
import { STOCK } from "./StockQuick";
import { Button } from "./ui/button";
import { dm } from "@/lib/checklist";
import { periodRange, type Period } from "@/lib/period";
import { addDays } from "@/lib/schedule";
import { amount } from "@/lib/stock";
import { getStockIn } from "@/lib/stock.functions";

type Kind = Extract<Period, "week" | "month">;

const VIEWS = [
  ["day", "Ngày"],
  ["week", "Tuần"],
  ["month", "Tháng"],
] as const;
export type InView = (typeof VIEWS)[number][0];

/** The one switch of "Hàng đã nhập": a day, a week or a month (Owner 2026-12-31: all in one place). */
export function InViews({ view, onView }: { view: InView; onView: (v: InView) => void }) {
  return (
    <div
      className="grid grid-cols-3 gap-1 rounded-xl bg-muted p-1"
      role="group"
      aria-label="Xem hàng đã nhập theo"
    >
      {VIEWS.map(([k, label]) => (
        <Button
          key={k}
          variant="ghost"
          className={`h-11 rounded-lg ${k === view ? "bg-card font-semibold shadow-sm hover:bg-card" : "text-muted-foreground"}`}
          aria-pressed={k === view}
          onClick={() => k !== view && onView(k)}
        >
          {label}
        </Button>
      ))}
    </div>
  );
}

/** What came in over a week or a month, one line per item (Owner 2026-12-31). A tap shows each delivery. */
export function StockIn({
  store,
  kind,
  date,
  today,
  onDate,
}: {
  store: string;
  kind: Kind;
  /** The day looked at before: its week or month comes first. */
  date: string;
  today: string;
  onDate: (d: string) => void;
}) {
  const { access } = useAuth();
  /** Any day inside the week or month on screen. */
  const [at, setAt] = useState(date);
  const { from, to } = periodRange(kind, at);
  const now = from <= today && today <= to;
  const fetch = useServerFn(getStockIn);
  const q = useQuery({
    queryKey: [STOCK, access?.userId, "in", store, from, to],
    queryFn: () => fetch({ data: { store, from, to } }),
    enabled: !!access && !!store && store !== "all",
    retry: false,
  });
  const name = kind === "week" ? "tuần" : "tháng";
  const d = q.data;
  return (
    <div className="space-y-4">
      <div className="flex items-center gap-2" role="group" aria-label={`Chọn ${name}`}>
        <Button
          variant="outline"
          className="size-12 shrink-0 px-0"
          aria-label={`${name === "tuần" ? "Tuần" : "Tháng"} trước`}
          onClick={() => setAt(addDays(from, -1))}
        >
          <ChevronLeft />
        </Button>
        <p className="flex h-12 min-w-0 flex-1 items-center justify-center rounded-md border bg-card px-2 text-center">
          <span>
            {now && <b>{kind === "week" ? "Tuần này, " : "Tháng này, "}</b>}
            {kind === "week"
              ? `${dm(from)} – ${dm(to)}`
              : `${now ? "" : "Tháng "}${from.slice(5, 7)}/${from.slice(0, 4)}`}
          </span>
        </p>
        <Button
          variant="outline"
          className="size-12 shrink-0 px-0"
          aria-label={`${name === "tuần" ? "Tuần" : "Tháng"} sau`}
          disabled={to >= today}
          onClick={() => setAt(addDays(to, 1))}
        >
          <ChevronRight />
        </Button>
      </div>
      {q.error ? (
        <LoadError text={q.error.message} onRetry={() => void q.refetch()} />
      ) : !d ? (
        <p role="status">Đang tải…</p>
      ) : (
        <section aria-label="Hàng đã nhập" className="rounded-xl border bg-card p-4">
          <div className="flex items-baseline justify-between gap-3 border-b pb-3">
            <h2 className="text-lg font-semibold">Hàng đã nhập</h2>
            <span className="shrink-0 text-sm font-semibold">
              {new Set(d.items.map((i) => i.item_id)).size} món
            </span>
          </div>
          {d.waiting > 0 && (
            <p className="mt-3 rounded-lg border border-amber-300 bg-amber-50 p-3 text-sm text-amber-950">
              Còn {d.waiting} bill chưa nhập số nên chưa cộng vào đây.
            </p>
          )}
          {!d.items.length ? (
            <p className="pt-3 text-sm text-muted-foreground">
              {kind === "week" ? "Tuần" : "Tháng"} {now ? "này" : "đó"} chưa ghi nhập hàng.
            </p>
          ) : (
            <ul className="divide-y">
              {d.items.map((i) => (
                <li key={`${i.item_id}${i.unit}`}>
                  <details className="group">
                    <summary className="flex min-h-14 cursor-pointer list-none items-center gap-3 py-2 [&::-webkit-details-marker]:hidden">
                      <span className="min-w-0 flex-1">
                        <span className="block">{i.item}</span>
                        <span className="block text-sm text-muted-foreground">
                          {i.moves.length} lần nhập
                        </span>
                      </span>
                      <b className="shrink-0">{amount(i)}</b>
                      <ChevronDown
                        aria-hidden
                        className="size-4 shrink-0 text-muted-foreground transition-transform group-open:rotate-180"
                      />
                    </summary>
                    <ul className="mb-3 divide-y rounded-lg bg-muted/50 px-3 text-sm">
                      {i.moves.map((m) => (
                        <li key={m.id}>
                          <button
                            type="button"
                            className="flex min-h-11 w-full items-center gap-3 py-2 text-left"
                            onClick={() => onDate(m.date)}
                          >
                            <b className="w-12 shrink-0">{dm(m.date)}</b>
                            <span className="min-w-0 flex-1 text-muted-foreground">
                              {[m.supplier, m.by].filter(Boolean).join(", ")}
                            </span>
                            <span className="shrink-0">
                              {amount({ ...m, unit: i.unit, sub_unit: i.sub_unit })}
                            </span>
                            <ChevronRight
                              aria-hidden
                              className="size-4 shrink-0 text-muted-foreground"
                            />
                          </button>
                        </li>
                      ))}
                    </ul>
                  </details>
                </li>
              ))}
            </ul>
          )}
        </section>
      )}
    </div>
  );
}
