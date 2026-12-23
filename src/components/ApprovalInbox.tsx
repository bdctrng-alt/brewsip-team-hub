import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useNavigate } from "@tanstack/react-router";
import { ClipboardList, ChevronRight } from "lucide-react";
import { getInbox } from "@/lib/inbox.functions";
import { INBOX, inboxRows, type InboxItem } from "@/lib/inbox";
import { useAuth } from "@/components/AuthProvider";
import { useStore } from "@/components/StoreContext";
import { LoadError } from "@/components/LoadError";

/**
 * Owner 2026-12-20: everything waiting for a Quản lý-or-higher decision, on Tổng quan.
 * Counts come from the database (SQL 44) with the same rules as each "Duyệt" button, so a
 * person only sees what they may decide. A row switches to that store and opens the page.
 */
export function ApprovalInbox() {
  const { access } = useAuth();
  const { store, setStore } = useStore();
  const navigate = useNavigate();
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
  const open = (r: InboxItem) => {
    const { href } = INBOX[r.kind];
    // Lịch làm works on one store only, so it needs the store even when "all" is picked.
    if (r.store_id && store !== r.store_id && (store !== "all" || href.startsWith("/lich-lam")))
      setStore(r.store_id);
    void navigate({ href });
  };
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
          <li key={`${r.kind}-${r.store_id ?? "all"}`}>
            <button
              type="button"
              onClick={() => open(r)}
              className="flex w-full items-center gap-3 px-3 py-2.5 text-left text-sm hover:bg-accent focus-visible:outline-2"
            >
              <span className="grid min-w-7 place-items-center rounded-full bg-blue-600 px-2 py-0.5 text-xs font-bold text-white">
                {r.count}
              </span>
              <span className="flex-1">
                {INBOX[r.kind].label}
                <span className="block text-xs text-muted-foreground">
                  {[r.store_name, r.note].filter(Boolean).join(" · ")}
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
