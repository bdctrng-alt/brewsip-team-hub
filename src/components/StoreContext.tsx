import { createContext, useContext, useEffect, useState, type ReactNode } from "react";

import { useAuth } from "./AuthProvider";

const Ctx = createContext<{ store: string; setStore: (s: string) => void }>({
  store: "all",
  setStore: () => {},
});

export function StoreProvider({ children }: { children: ReactNode }) {
  const [store, setStore] = useState("all");
  const { access } = useAuth();
  useEffect(() => {
    if (!access) return;
    if (store === "all" && access.owner) return;
    if (!access.stores.some((s) => s.id === store))
      setStore(access.owner ? "all" : (access.stores[0]?.id ?? ""));
  }, [access, store]);
  return <Ctx.Provider value={{ store, setStore }}>{children}</Ctx.Provider>;
}
export const useStore = () => useContext(Ctx);
