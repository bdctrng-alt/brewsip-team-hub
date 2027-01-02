import { createFileRoute } from "@tanstack/react-router";
import { z } from "zod";
import { PageHeader } from "@/components/AppShell";
import { LoadError } from "@/components/LoadError";
import { StockToday } from "@/components/StockAdmin";
import { StockCount } from "@/components/StockCount";
import { useAuth } from "@/components/AuthProvider";
import { StockChain } from "@/components/StockChain";
import { StockItems } from "@/components/StockItems";
import { MorningCount } from "@/components/StockMorning";
import { StockQuick, useStockDay } from "@/components/StockQuick";
import { PickStoreNotice, useStore } from "@/components/StoreContext";
import { Button } from "@/components/ui/button";
import { addDays } from "@/lib/schedule";
import { morningDue } from "@/lib/stock";

export const Route = createFileRoute("/_authenticated/kho")({
  validateSearch: z.object({
    tab: z.string().optional(),
    date: z.string().optional(),
    bu: z.boolean().optional(),
    /** The part on screen in Xem kho; none = all of them as tiles. */
    mo: z.string().optional(),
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
type Tab = (typeof DAILY)[number][0] | "hom-nay" | "danh-sach";

function Stock() {
  const { store } = useStore();
  const { access } = useAuth();
  const search = Route.useSearch();
  const navigate = Route.useNavigate();
  const q = useStockDay(store);
  const d = q.data;
  const waiting = d?.bills.filter((b) => !b.done).length;
  // Quản lý and above either look at a day ("hom-nay") or write something down like the shift does.
  const tab: Tab =
    DAILY.find(([k]) => k === search.tab)?.[0] ??
    (search.tab === "danh-sach" && d?.can_edit_items
      ? "danh-sach"
      : d?.can_manage
        ? "hom-nay"
        : morningDue(d)
          ? "kiem-hang"
          : "da-lam");
  const writing = tab !== "hom-nay" && tab !== "danh-sach";
  const go = (k: Tab) => void navigate({ search: { tab: k } });
  const part = tab in PARTS ? PARTS[tab as keyof typeof PARTS] : null;
  const date = z.iso.date().safeParse(search.date).success ? search.date : undefined;
  return (
    <>
      <PageHeader
        title={tab === "danh-sach" ? "Danh sách món" : "Kho hàng"}
        desc={
          tab === "danh-sach"
            ? "Món nào có trong kho, kiểm thế nào"
            : "Ghi trong ca, kiểm hàng cuối ngày"
        }
        action={
          store !== "all" &&
          d?.can_edit_items && (
            <Button
              variant="outline"
              className="min-h-11"
              onClick={() => go(tab === "danh-sach" ? "hom-nay" : "danh-sach")}
            >
              {tab === "danh-sach" ? "Về kho" : "Danh sách món"}
            </Button>
          )
        }
      />
      <PickStoreNotice what="xem kho" />
      {store === "all" && access?.owner && <StockChain />}
      {store !== "all" &&
        (q.error ? (
          <LoadError text={q.error.message} onRetry={() => void q.refetch()} />
        ) : !d ? (
          <p role="status">Đang tải…</p>
        ) : (
          <div className="max-w-2xl">
            {tab !== "danh-sach" && (
              <nav className="mb-4 space-y-3" aria-label="Các mục của kho">
                {d.can_manage && (
                  <div className="grid grid-cols-2 gap-1 rounded-xl bg-muted p-1">
                    {(
                      [
                        ["hom-nay", "Xem kho", !writing],
                        ["nhap-hang", "Ghi trong ca", writing],
                      ] as const
                    ).map(([k, v, on]) => (
                      <Button
                        key={k}
                        variant="ghost"
                        className={`h-11 rounded-lg ${on ? "bg-card font-semibold shadow-sm hover:bg-card" : "text-muted-foreground"}`}
                        aria-current={on ? "page" : undefined}
                        onClick={() => !on && go(k)}
                      >
                        {v}
                      </Button>
                    ))}
                  </div>
                )}
                {writing && (
                  <div className="grid grid-cols-4 gap-1.5">
                    {DAILY.map(([k, v]) => (
                      <Button
                        key={k}
                        variant="outline"
                        className={`relative h-12 rounded-xl px-0 text-[13px] max-[359px]:text-[11px] ${tab === k ? "border-2 border-primary font-semibold text-primary" : ""}`}
                        aria-current={tab === k ? "page" : undefined}
                        onClick={() => go(k)}
                      >
                        {v}
                        {k === "nhap-hang" && !!waiting && d.can_take_bills && (
                          <span className="absolute -right-1 -top-2 rounded-full bg-amber-500 px-1.5 text-xs text-white">
                            {waiting}
                          </span>
                        )}
                      </Button>
                    ))}
                  </div>
                )}
              </nav>
            )}
            {tab === "hom-nay" && (
              <StockToday
                key={store}
                store={store}
                date={date}
                part={search.mo}
                onDate={(x, mo) => void navigate({ search: { tab: "hom-nay", date: x, mo } })}
                onPart={(mo) => {
                  void navigate({ search: { tab: "hom-nay", date, mo } });
                }}
              />
            )}
            {part && (
              <StockQuick
                key={store}
                store={store}
                d={d}
                part={part}
                late={!!search.bu}
                {...(d.can_manage && {
                  onDays: () =>
                    void navigate({
                      search: { tab: "hom-nay", mo: "in", date: addDays(d.today, -1) },
                    }),
                })}
              />
            )}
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
