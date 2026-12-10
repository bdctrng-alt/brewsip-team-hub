import { createContext, useContext, useState, type ReactNode } from "react";
import type { Access } from "@/lib/access";

import { useAuth } from "./AuthProvider";

const Ctx = createContext<{ store: string; setStore: (s: string) => void }>({
  store: "all",
  setStore: () => {},
});

// Everyone starts on their first store, so create buttons are visible right away.
// An Owner can still switch to "Tất cả cửa hàng" to see every store at once.
export function StoreProvider({ children }: { children: ReactNode }) {
  const [chosen, setStore] = useState("");
  const { access } = useAuth();
  const store = resolveStore(access, chosen);
  return <Ctx.Provider value={{ store, setStore }}>{children}</Ctx.Provider>;
}
export function resolveStore(access: Access | null, chosen: string) {
  if (!access) return "all";
  if (chosen === "all" && access.owner) return "all";
  if (access.stores.some((s) => s.id === chosen)) return chosen;
  const first = access.stores.find((s) => s.is_active) ?? access.stores[0];
  return first?.id ?? (access.owner ? "all" : "");
}
export const useStore = () => useContext(Ctx);

export function PickStoreNotice({ what }: { what: string }) {
  const { store, setStore } = useStore();
  const { access } = useAuth();
  if (store !== "all") return null;
  return (
    <div role="note" className="mb-4 rounded-xl border border-primary/40 bg-primary/5 p-4 text-sm">
      <p className="font-medium">Đang xem tất cả cửa hàng. Chọn một cửa hàng để {what}:</p>
      <div className="mt-3 flex flex-wrap gap-2">
        {(access?.stores ?? [])
          .filter((s) => s.is_active)
          .map((s) => (
            <button
              key={s.id}
              type="button"
              className="rounded-md border bg-background px-3 py-1.5 font-medium hover:bg-muted"
              onClick={() => setStore(s.id)}
            >
              {s.store_name}
            </button>
          ))}
      </div>
    </div>
  );
}
