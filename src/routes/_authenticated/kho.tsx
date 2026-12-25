import { createFileRoute } from "@tanstack/react-router";
import { z } from "zod";
import { PageHeader } from "@/components/AppShell";
import { LoadError } from "@/components/LoadError";
import { StockOrder, StockToday } from "@/components/StockAdmin";
import { StockCount } from "@/components/StockCount";
import { StockItems } from "@/components/StockItems";
import { StockQuick, useStockDay } from "@/components/StockQuick";
import { PickStoreNotice, useStore } from "@/components/StoreContext";
import { Button } from "@/components/ui/button";

export const Route = createFileRoute("/_authenticated/kho")({
  validateSearch: z.object({ tab: z.string().optional(), date: z.string().optional() }),
  head: () => ({
    meta: [
      { title: "Kho hàng — Brewsip Staff" },
      { name: "description", content: "Nhập hàng, xuất hàng và kiểm hàng cuối ngày tại Brewsip" },
    ],
  }),
  component: Stock,
});

const STAFF = [
  ["ghi-nhanh", "Ghi nhanh"],
  ["kiem-hang", "Kiểm hàng"],
] as const;
const MANAGER = [
  ["hom-nay", "Hôm nay"],
  ["can-dat", "Cần đặt"],
  ...STAFF,
  ["danh-sach", "Danh sách món"],
] as const;

function Stock() {
  const { store } = useStore();
  const search = Route.useSearch();
  const navigate = Route.useNavigate();
  const q = useStockDay(store);
  const d = q.data;
  const waiting = d?.bills.filter((b) => !b.done).length;
  const tabs = d?.can_manage ? MANAGER : STAFF;
  const tab = tabs.find(([k]) => k === search.tab)?.[0] ?? tabs[0][0];
  const date = z.iso.date().safeParse(search.date).success ? search.date : undefined;
  return (
    <>
      <PageHeader title="Kho hàng" desc="Ghi nhanh trong ca, kiểm hàng cuối ngày" />
      <PickStoreNotice what="xem kho" />
      {store !== "all" &&
        (q.error ? (
          <LoadError text={q.error.message} onRetry={() => void q.refetch()} />
        ) : !d ? (
          <p role="status">Đang tải…</p>
        ) : (
          <div className="max-w-2xl">
            <nav className="mb-4 flex gap-2 overflow-x-auto pb-1" aria-label="Các mục của kho">
              {tabs.map(([k, v]) => (
                <Button
                  key={k}
                  className="min-h-11 shrink-0"
                  variant={tab === k ? "default" : "outline"}
                  aria-current={tab === k ? "page" : undefined}
                  onClick={() => void navigate({ search: { tab: k } })}
                >
                  {v}
                  {k === "hom-nay" && !!waiting && (
                    <span className="ml-1 rounded-full bg-amber-500 px-2 text-xs text-white">
                      {waiting}
                    </span>
                  )}
                </Button>
              ))}
            </nav>
            {tab === "hom-nay" && (
              <StockToday
                key={store}
                store={store}
                date={date}
                onDate={(x) => void navigate({ search: { tab: "hom-nay", date: x } })}
                onOrder={() => void navigate({ search: { tab: "can-dat" } })}
              />
            )}
            {tab === "can-dat" && <StockOrder key={store} store={store} />}
            {tab === "ghi-nhanh" && <StockQuick key={store} store={store} d={d} />}
            {tab === "kiem-hang" && <StockCount key={store} store={store} d={d} />}
            {tab === "danh-sach" && <StockItems key={store} store={store} d={d} />}
          </div>
        ))}
    </>
  );
}
