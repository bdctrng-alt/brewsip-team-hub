import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useNavigate } from "@tanstack/react-router";
import { ChevronRight, Wallet } from "lucide-react";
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
    <section
      aria-label="Chưa nhập lương"
      className="mb-5 rounded-xl border border-amber-300 bg-amber-50 p-4 dark:bg-amber-950/30"
    >
      <h2 className="mb-2 flex items-center gap-2 font-semibold">
        <Wallet className="size-5" /> {q.data.length} người chưa nhập lương
      </h2>
      <ul className="divide-y rounded-lg border bg-card">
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
    </section>
  );
}
