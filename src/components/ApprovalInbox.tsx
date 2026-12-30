import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useNavigate } from "@tanstack/react-router";
import { Bell, ChevronRight } from "lucide-react";
import { getInbox, seenInbox } from "@/lib/inbox.functions";
import {
  INBOX,
  inboxRows,
  isMonthly,
  monthsToLook,
  noCountDate,
  type InboxItem,
  type MonthlyKind,
} from "@/lib/inbox";
import { getAdvanceList, getPayrollMonth } from "@/lib/payroll.functions";
import { getBonusMonth } from "@/lib/bonus-sheet.functions";
import { getRevenueMonth } from "@/lib/revenue.functions";
import { localDate } from "@/lib/performance";
import { jumpTo } from "@/lib/jump";
import { useAuth } from "@/components/AuthProvider";
import { useStore } from "@/components/StoreContext";
import { LoadError } from "@/components/LoadError";
import { useSave } from "@/components/useSave";
import { Button } from "@/components/ui/button";
import { Popover, PopoverContent, PopoverTrigger } from "@/components/ui/popover";
import { isFrontline } from "@/lib/access";
import { reopenPage } from "@/lib/reopen";
import { confirmLeave, setUnsaved } from "@/lib/unsaved";

/** The first month with something of this kind still waiting; "" = let the page open on this month. */
function useWaitingMonth() {
  const payroll = useServerFn(getPayrollMonth);
  const advances = useServerFn(getAdvanceList);
  const bonus = useServerFn(getBonusMonth);
  const revenue = useServerFn(getRevenueMonth);
  const waits: Record<MonthlyKind, (d: { store: string; month: string }) => Promise<boolean>> = {
    payroll: async (data) => (await payroll({ data })).sheet?.status === "submitted",
    advance: async (data) =>
      (await advances({ data })).requests.some((a) => a.status === "pending"),
    bonus_sheet: async (data) =>
      (await bonus({ data })).some((s) => s.sheet?.status === "submitted"),
    kpi_target: async (data) =>
      (await revenue({ data })).some((s) => s.kpi?.target_status === "pending"),
    kpi_split: async (data) =>
      (await revenue({ data })).some((s) => s.kpi?.split_status === "submitted"),
  };
  return async (kind: MonthlyKind, store: string) => {
    const months = monthsToLook(localDate().slice(0, 7));
    // A month that cannot be read (e.g. not started) is simply not the one.
    const found = await Promise.all(
      months.map((month) => waits[kind]({ store, month }).catch(() => false)),
    );
    return months[found.indexOf(true)] ?? "";
  };
}

const keyOf = (r: InboxItem) => `${r.kind}-${r.store_id ?? "all"}`;

/** Goes to the first thing of this kind waiting at that store; also for notices on the phone (SQL 95). */
export function useOpenInbox() {
  const { store, setStore } = useStore();
  const navigate = useNavigate();
  const waitingMonth = useWaitingMonth();
  const [opening, setOpening] = useState("");
  const open = async (r: InboxItem) => {
    // Asked once here, not again by the store switch and by the page.
    if (!confirmLeave()) return;
    setUnsaved(false);
    let { href } = INBOX[r.kind];
    if (isMonthly(r.kind) && r.store_id) {
      setOpening(keyOf(r));
      const month = await waitingMonth(r.kind, r.store_id);
      setOpening("");
      if (month) href += `${href.includes("?") ? "&" : "?"}month=${month}`;
    }
    const evening = r.kind === "no_count" ? noCountDate(r.note, localDate()) : "";
    if (evening) href += `&date=${evening}`;
    // Counted per store, so that store is what has to be on screen; no store = the whole chain.
    const target = r.store_id ?? "all";
    if (store !== target) setStore(target);
    const here = window.location.pathname === href.split("?")[0];
    await navigate({ href });
    jumpTo(r.kind);
    // Already on that page: its tabs, day and folded rows start over, as when coming from another page.
    if (here) reopenPage();
  };
  return { opening, open };
}

/** Nothing may be left to do about it: puts the notice away for this person only (SQL 107). */
function SeenButton({ r, store, days }: { r: InboxItem; store: string; days: string[] }) {
  const kind = r.kind === "cup_diff" ? "cup_diff" : "no_count";
  const fn = useServerFn(seenInbox);
  const save = useSave(() => fn({ data: { store, kind, days } }), ["v1-inbox"], undefined, {
    doing: "Đang tắt thông báo…",
    done: () =>
      kind === "cup_diff"
        ? "Đã tắt. Xem lại ở Kho hàng, mục Cốc lẻ."
        : "Đã tắt. Xem lại ở Kho hàng, mục Những tối không kiểm hàng.",
  });
  return (
    <Button
      variant="outline"
      className="mr-3 min-h-11 shrink-0 px-3"
      disabled={save.pending}
      onClick={() => save.run(undefined)}
    >
      Đã biết
    </Button>
  );
}

/**
 * Owner 2026-12-20: everything waiting for a Quản lý-or-higher decision. Owner 2026-12-29: not a box
 * on Tổng quan but one button with the number in the top bar, so the next thing is a tap away on any page.
 * Counts come from the database (SQL 44) with the same rules as each "Duyệt" button, so a
 * person only sees what they may decide. A row switches to that store and jumps to the first thing waiting.
 * Every save refreshes the number (router.tsx). Nhân viên / Trưởng ca see the button only when they have something.
 */
export function InboxButton() {
  const { access } = useAuth();
  const { opening, open } = useOpenInbox();
  const [shown, setShown] = useState(false);
  const fetch = useServerFn(getInbox);
  const q = useQuery({
    queryKey: ["v1-inbox", access?.userId],
    queryFn: () => fetch(),
    enabled: !!access,
    retry: false,
    staleTime: 0,
    refetchOnWindowFocus: true,
    refetchInterval: 60_000,
  });
  const rows = inboxRows(q.data ?? []);
  const total = rows.reduce((n, r) => n + r.count, 0);
  if (!access || (!total && isFrontline(access))) return null;
  return (
    <Popover
      open={shown}
      onOpenChange={(v) => {
        setShown(v);
        if (v) void q.refetch();
      }}
    >
      <PopoverTrigger asChild>
        <Button
          variant="ghost"
          size="icon"
          className="relative mr-1 size-10 shrink-0"
          aria-label={total ? `Việc cần bạn duyệt: ${total}` : "Việc cần bạn duyệt"}
        >
          <Bell className="mt-1 size-6" />
          {total > 0 && (
            <span className="absolute left-5 top-0 grid h-[18px] min-w-[18px] place-items-center rounded-full bg-red-600 px-1 text-[10px] font-bold leading-none text-white">
              {total > 99 ? "99+" : total}
            </span>
          )}
        </Button>
      </PopoverTrigger>
      <PopoverContent
        align="end"
        collisionPadding={12}
        className="flex max-h-[min(var(--radix-popover-content-available-height),36rem)] w-[min(24rem,calc(100vw-1.5rem))] flex-col overflow-hidden p-0"
      >
        <h2 className="border-b px-4 py-3 font-semibold">
          Việc cần bạn duyệt{total > 0 && ` (${total})`}
        </h2>
        {q.error ? (
          <div className="p-3">
            <LoadError text={q.error.message} onRetry={() => void q.refetch()} />
          </div>
        ) : !rows.length ? (
          <p role="status" className="px-4 py-5 text-sm text-muted-foreground">
            {q.isPending ? "Đang tải…" : "Không còn việc nào chờ bạn duyệt."}
          </p>
        ) : (
          <ul className="divide-y overflow-y-auto overscroll-contain">
            {rows.map((r) => (
              <li key={keyOf(r)} className="flex items-center">
                <button
                  type="button"
                  disabled={!!opening}
                  onClick={() => void open(r).then(() => setShown(false))}
                  className="flex min-w-0 flex-1 items-center gap-3 px-4 py-3 text-left text-sm hover:bg-accent focus-visible:outline-2"
                >
                  <span className="grid min-w-7 place-items-center rounded-full bg-blue-600 px-2 py-0.5 text-xs font-bold text-white">
                    {r.count}
                  </span>
                  <span className="flex-1">
                    {INBOX[r.kind].label}
                    <span className="block text-xs text-muted-foreground">
                      {opening === keyOf(r)
                        ? "Đang mở…"
                        : [r.store_name, r.note].filter(Boolean).join(" · ")}
                    </span>
                  </span>
                  {!r.days && <ChevronRight className="size-4 text-muted-foreground" />}
                </button>
                {r.days && r.store_id && <SeenButton r={r} store={r.store_id} days={r.days} />}
              </li>
            ))}
          </ul>
        )}
      </PopoverContent>
    </Popover>
  );
}
