import { useSyncExternalStore } from "react";

/** Starts the open page over (AppShell uses the number as its key), e.g. for a second notice on the same page. */
let run = 0;
const listeners = new Set<() => void>();
export function reopenPage() {
  run += 1;
  listeners.forEach((l) => l());
}
const subscribe = (l: () => void) => {
  listeners.add(l);
  return () => void listeners.delete(l);
};
export const usePageRun = () =>
  useSyncExternalStore(
    subscribe,
    () => run,
    () => 0,
  );
