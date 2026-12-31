import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useNavigate } from "@tanstack/react-router";
import { ChevronDown, ChevronRight, Wallet } from "lucide-react";
import { getNoPay } from "@/lib/overview.functions";
import { useAuth } from "@/components/AuthProvider";
import { useStore } from "@/components/StoreContext";

/** Owner 2026-12-29: people without a salary are a notice, not a line of So sánh các cửa hàng. */
export function NoPayNotice() {
  const { access } = useAuth();
  const { store, setStore } = useStore();
  const navigate = useNavigate();
  const fetch = useServerFn(getNoPay);
  const q = useQuery({
    queryKey: ["v1-employees", "no-pay", access?.userId],
    queryFn: () => fetch(),
    enabled: !!access?.owner,
    retry: false,
  });
  // Only a reminder: when it cannot be read, Tổng quan simply goes without it.
  if (!q.data?.length) return null;
  return (
    // One line until it is tapped: the names pushed the whole Tổng quan off the screen.
    <details
      aria-label="Chưa nhập lương"
      className="group mb-4 rounded-xl border border-amber-300 bg-amber-50 dark:bg-amber-950/30"
    >
      <summary className="flex min-h-12 cursor-pointer list-none items-center gap-2 px-4 py-2 font-semibold [&::-webkit-details-marker]:hidden">
        <Wallet aria-hidden className="size-5 shrink-0" />
        <span className="flex-1">{q.data.length} người chưa nhập lương</span>
        <ChevronDown
          aria-hidden
          className="size-4 shrink-0 transition-transform group-open:rotate-180"
        />
      </summary>
      <ul className="mx-4 mb-4 divide-y rounded-lg border bg-card">
        {q.data.map((e) => (
          <li key={e.id}>
            <button
              type="button"
              className="flex w-full items-center gap-3 px-3 py-2.5 text-left text-sm hover:bg-accent focus-visible:outline-2"
              onClick={() => {
                if (store !== e.store_id) setStore(e.store_id);
                void navigate({ to: "/nhan-su", search: { q: e.full_name } });
              }}
            >
              <span className="flex-1">
                {e.full_name}
                <span className="block text-xs text-muted-foreground">
                  {access?.stores.find((s) => s.id === e.store_id)?.store_name}
                </span>
              </span>
              <ChevronRight className="size-4 text-muted-foreground" />
            </button>
          </li>
        ))}
      </ul>
    </details>
  );
}
