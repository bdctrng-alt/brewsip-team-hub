import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useNavigate } from "@tanstack/react-router";
import { ClipboardList, ChevronRight } from "lucide-react";
import { getInbox } from "@/lib/inbox.functions";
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
    void navigate({ href });
    jumpTo(r.kind);
  };
  return { opening, open };
}

/**
 * Owner 2026-12-20: everything waiting for a Quản lý-or-higher decision, on Tổng quan.
 * Counts come from the database (SQL 44) with the same rules as each "Duyệt" button, so a
 * person only sees what they may decide. A row switches to that store and jumps to the first thing waiting.
 */
export function ApprovalInbox() {
  const { access } = useAuth();
  const { opening, open } = useOpenInbox();
  const fetch = useServerFn(getInbox);
  const q = useQuery({
    queryKey: ["v1-inbox", access?.userId],
    queryFn: () => fetch(),
    enabled: !!access,
    retry: false,
    staleTime: 0,
    refetchOnWindowFocus: true,
  });
  const rows = inboxRows(q.data ?? []);
  if (q.error) return <LoadError text={q.error.message} onRetry={() => void q.refetch()} />;
  if (!rows.length) return null;
  const total = rows.reduce((n, r) => n + r.count, 0);
  return (
    <section
      aria-label="Cần duyệt"
      className="mb-5 rounded-xl border border-blue-300 bg-blue-50 p-4 dark:bg-blue-950/30"
    >
      <h2 className="mb-2 flex items-center gap-2 font-semibold">
        <ClipboardList className="size-5" /> Việc cần bạn duyệt ({total})
      </h2>
      <ul className="divide-y rounded-lg border bg-card">
        {rows.map((r) => (
          <li key={keyOf(r)}>
            <button
              type="button"
              disabled={!!opening}
              onClick={() => void open(r)}
              className="flex w-full items-center gap-3 px-3 py-2.5 text-left text-sm hover:bg-accent focus-visible:outline-2"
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
              <ChevronRight className="size-4 text-muted-foreground" />
            </button>
          </li>
        ))}
      </ul>
    </section>
  );
}
