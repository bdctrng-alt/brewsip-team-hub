import { createContext, useCallback, useContext, useState, type ReactNode } from "react";
import type { Access } from "@/lib/access";
import { confirmLeave } from "@/lib/unsaved";

import { useAuth } from "./AuthProvider";

const Ctx = createContext<{ store: string; setStore: (s: string) => void }>({
  store: "all",
  setStore: () => {},
});

// Everyone starts on their first store, so create buttons are visible right away.
// An Owner can still switch to "Tất cả cửa hàng" to see every store at once.
// L5: the choice survives a reload. It is kept per account in localStorage and is only ever a
// hint: resolveStore accepts it only when it is one of the caller's verified stores.
const KEY = "brewsip.store.";
function readSaved(userId: string | undefined) {
  if (!userId || typeof window === "undefined") return "";
  try {
    return window.localStorage.getItem(KEY + userId) ?? "";
  } catch {
    return "";
  }
}
export function StoreProvider({ children }: { children: ReactNode }) {
  const { access } = useAuth();
  const userId = access?.userId;
  const [picked, setPicked] = useState<{ user: string | undefined; store: string } | null>(null);
  const chosen = picked && picked.user === userId ? picked.store : readSaved(userId);
  const store = resolveStore(access, chosen);
  const setStore = useCallback(
    (s: string) => {
      if (!confirmLeave()) return;
      setPicked({ user: userId, store: s });
      if (!userId) return;
      try {
        window.localStorage.setItem(KEY + userId, s);
      } catch {
        // Private mode: the choice simply lasts until reload.
      }
    },
    [userId],
  );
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
