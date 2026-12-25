import { useEffect } from "react";
import { useBlocker } from "@tanstack/react-router";
import { confirmLeave, setUnsaved } from "@/lib/unsaved";

/** Asks before leaving the week, the tab or the page while there are unsaved ticks. */
export function useUnsavedWarning(dirty: boolean) {
  useEffect(() => {
    setUnsaved(dirty);
    return () => setUnsaved(false);
  }, [dirty]);
  useBlocker({
    shouldBlockFn: () => dirty && !confirmLeave(),
    enableBeforeUnload: () => dirty,
    disabled: !dirty,
  });
}
