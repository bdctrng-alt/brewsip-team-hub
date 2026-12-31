import type { ReactNode } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { ChevronDown, ChevronRight } from "lucide-react";
import { useAuth } from "./AuthProvider";
import { LoadError } from "./LoadError";
import { STOCK } from "./StockQuick";
import { dm, hm } from "@/lib/checklist";
import type { MissedDay } from "@/lib/stock";
import { getMissedCounts } from "@/lib/stock.functions";

/** A folded list of the days worth going through, under the day itself in Xem kho. */
export function HistoryCard({
  title,
  count,
  unit,
  children,
}: {
  title: string;
  count: number;
  unit: string;
  children: ReactNode;
}) {
  return (
    <details className="group rounded-xl border bg-card open:[&>summary]:font-semibold">
      <summary className="flex min-h-14 cursor-pointer list-none items-center gap-3 px-4 py-2 [&::-webkit-details-marker]:hidden">
        <span className="min-w-0 flex-1">
          <span className="block">{title}</span>
          <span className="block text-sm text-muted-foreground">60 ngày gần đây</span>
        </span>
        <span
          className={`shrink-0 text-sm ${count ? "font-semibold text-red-700" : "text-muted-foreground"}`}
        >
          {count ? `${count} ${unit}` : "Không có"}
        </span>
        <ChevronDown
          aria-hidden
          className="size-4 shrink-0 text-muted-foreground transition-transform group-open:rotate-180"
        />
      </summary>
      <div className="px-4 pb-4 text-sm">{children}</div>
    </details>
  );
}

/** "Khải 3 tối, Lan 1 tối", most first. */
function byPerson(list: MissedDay[]) {
  const n = new Map<string, number>();
  for (const x of list) if (x.by) n.set(x.by, (n.get(x.by) ?? 0) + 1);
  return [...n]
    .sort((a, b) => b[1] - a[1])
    .map(([who, k]) => `${who} ${k} tối`)
    .join(", ");
}

/** The evenings nobody counted, to go through afterwards (Owner 2026-12-31). A row opens that day. */
export function MissedCounts({ store, onDate }: { store: string; onDate: (d: string) => void }) {
  const { access } = useAuth();
  const fetch = useServerFn(getMissedCounts);
  const q = useQuery({
    queryKey: [STOCK, access?.userId, "missed", store],
    queryFn: () => fetch({ data: { store } }),
    enabled: !!access && !!store && store !== "all",
    retry: false,
  });
  if (q.error) return <LoadError text={q.error.message} onRetry={() => void q.refetch()} />;
  const list = q.data;
  if (!list) return null;
  return (
    <HistoryCard title="Những tối không kiểm hàng" count={list.length} unit="tối">
      {!list.length ? (
        <p className="text-muted-foreground">Tối nào cũng có người kiểm hàng.</p>
      ) : (
        <>
          <p className="pb-2 text-muted-foreground">Người ra ca cuối: {byPerson(list)}.</p>
          <ul className="divide-y border-t">
            {list.map((x) => (
              <li key={x.date}>
                <button
                  type="button"
                  className="flex min-h-12 w-full items-center gap-3 py-2 text-left"
                  onClick={() => {
                    onDate(x.date);
                    window.scrollTo({ top: 0 });
                  }}
                >
                  <b className="w-12 shrink-0 text-base">{dm(x.date)}</b>
                  <span className="min-w-0 flex-1">
                    {x.by} {x.at ? `ra ca ${hm(x.at)}` : "chưa có giờ ra ca"}
                    {x.skipped && (
                      <span className="block text-amber-800">App đã nhắc nhưng vẫn ra ca</span>
                    )}
                  </span>
                  <ChevronRight aria-hidden className="size-4 shrink-0 text-muted-foreground" />
                </button>
              </li>
            ))}
          </ul>
        </>
      )}
    </HistoryCard>
  );
}
