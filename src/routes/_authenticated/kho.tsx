import { createFileRoute } from "@tanstack/react-router";
import { z } from "zod";
import { PageHeader } from "@/components/AppShell";
import { LoadError } from "@/components/LoadError";
import { StockToday } from "@/components/StockAdmin";
import { StockCount } from "@/components/StockCount";
import { StockItems } from "@/components/StockItems";
import { MorningCount } from "@/components/StockMorning";
import { StockQuick, useStockDay } from "@/components/StockQuick";
import { PickStoreNotice, useStore } from "@/components/StoreContext";
import { Button } from "@/components/ui/button";
import { morningDue } from "@/lib/stock";

export const Route = createFileRoute("/_authenticated/kho")({
  validateSearch: z.object({
    tab: z.string().optional(),
    date: z.string().optional(),
    bu: z.boolean().optional(),
  }),
  head: () => ({
    meta: [
      { title: "Kho hàng — Brewsip Staff" },
      { name: "description", content: "Nhập hàng, xuất hàng và kiểm hàng cuối ngày tại Brewsip" },
    ],
  }),
  component: Stock,
});

/** One row that fits a phone, the same for everybody (Owner 2026-12-25). */
const DAILY = [
  ["nhap-hang", "Nhập hàng"],
  ["da-lam", "Đã làm"],
  ["xuat-hang", "Xuất hàng"],
  ["kiem-hang", "Kiểm hàng"],
] as const;
const PARTS = { "nhap-hang": "in", "da-lam": "make", "xuat-hang": "out" } as const;
/** Quản lý and above, in a row of its own. "Tổng hợp" shows any day, so it is not named "Hôm nay". */
const MANAGER = [
  ["hom-nay", "Tổng hợp"],
  ["danh-sach", "Danh sách món"],
] as const;

function Stock() {
  const { store } = useStore();
  const search = Route.useSearch();
  const navigate = Route.useNavigate();
  const q = useStockDay(store);
  const d = q.data;
  const waiting = d?.bills.filter((b) => !b.done).length;
  const manager = d?.can_manage
    ? MANAGER.filter(([k]) => k !== "danh-sach" || d.can_edit_items)
    : [];
  const tab =
    [...DAILY, ...manager].find(([k]) => k === search.tab)?.[0] ??
    (d?.can_manage ? "hom-nay" : morningDue(d) ? "kiem-hang" : "da-lam");
  const part = tab in PARTS ? PARTS[tab as keyof typeof PARTS] : null;
  const date = z.iso.date().safeParse(search.date).success ? search.date : undefined;
  return (
    <>
      <PageHeader title="Kho hàng" desc="Ghi trong ca, kiểm hàng cuối ngày" />
      <PickStoreNotice what="xem kho" />
      {store !== "all" &&
        (q.error ? (
          <LoadError text={q.error.message} onRetry={() => void q.refetch()} />
        ) : !d ? (
          <p role="status">Đang tải…</p>
        ) : (
          <div className="max-w-2xl">
            <nav className="mb-4 space-y-2" aria-label="Các mục của kho">
              {manager.length > 0 && (
                <div className="flex gap-2">
                  {manager.map(([k, v]) => (
                    <Button
                      key={k}
                      size="sm"
                      className="min-h-11 flex-1"
                      variant={tab === k ? "default" : "outline"}
                      aria-current={tab === k ? "page" : undefined}
                      onClick={() => void navigate({ search: { tab: k } })}
                    >
                      {v}
                      {k === "hom-nay" && !!waiting && (
                        <span className="rounded-full bg-amber-500 px-2 text-xs text-white">
                          {waiting}
                        </span>
                      )}
                    </Button>
                  ))}
                </div>
              )}
              <div className="grid grid-cols-4 gap-1.5">
                {DAILY.map(([k, v]) => (
                  <Button
                    key={k}
                    variant="outline"
                    className={`relative h-12 rounded-xl px-0 text-[13px] max-[359px]:text-[11px] ${tab === k ? "border-2 border-primary font-semibold text-primary" : ""}`}
                    aria-current={tab === k ? "page" : undefined}
                    onClick={() => void navigate({ search: { tab: k } })}
                  >
                    {v}
                    {k === "nhap-hang" && !!waiting && d.can_take_bills && !d.can_manage && (
                      <span className="absolute -right-1 -top-2 rounded-full bg-amber-500 px-1.5 text-xs text-white">
                        {waiting}
                      </span>
                    )}
                  </Button>
                ))}
              </div>
            </nav>
            {tab === "hom-nay" && (
              <StockToday
                key={store}
                store={store}
                date={date}
                onDate={(x) => void navigate({ search: { tab: "hom-nay", date: x } })}
              />
            )}
            {part && <StockQuick key={store} store={store} d={d} part={part} late={!!search.bu} />}
            {tab === "kiem-hang" && (
              <div className="space-y-5">
                {d.morning && <MorningCount key={store} store={store} d={d} m={d.morning} />}
                {/* One thing at a time: the closing list comes back at noon, unless last night's is still missing. */}
                {(!d.morning?.open ||
                  d.count_day !== d.today ||
                  (d.can_manage && !morningDue(d))) && (
                  <StockCount
                    key={`${store}-count`}
                    store={store}
                    d={d}
                    onLate={() => void navigate({ search: { tab: "da-lam", bu: true } })}
                  />
                )}
              </div>
            )}
            {tab === "danh-sach" && <StockItems key={store} store={store} d={d} />}
          </div>
        ))}
    </>
  );
}
