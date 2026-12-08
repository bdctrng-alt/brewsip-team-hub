import { createContext, useContext, useState, type ReactNode } from "react";

const Ctx = createContext<{ store: string; setStore: (s: string) => void }>({
  store: "all",
  setStore: () => {},
});

export function StoreProvider({ children }: { children: ReactNode }) {
  const [store, setStore] = useState("all");
  return <Ctx.Provider value={{ store, setStore }}>{children}</Ctx.Provider>;
}
export const useStore = () => useContext(Ctx);
