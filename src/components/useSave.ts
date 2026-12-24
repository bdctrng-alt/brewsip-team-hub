import { useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "sonner";

/** Says at the bottom of the screen what is being written and then what was written, instead of "Đã lưu.". */
export type Say<T> = {
  doing: string;
  done: (d: T) => string;
  /** Runs when the person taps "Hoàn tác" in the notice; undefined = no such button. */
  undo?: (d: T) => (() => void) | undefined;
};
// The same notice as in saved-toast.ts, so there is never more than one.
const NOTICE = { id: "saved", action: undefined };

/**
 * Runs one save, keeps its error text and refreshes the lists in `keys` when it worked.
 * The mutation answers "" on success, which is what the "Đã lưu." notice looks for (saved-toast.ts).
 */
export function useSave<T>(
  action: (d: T) => Promise<unknown>,
  keys: string[],
  onDone?: () => void,
  say?: Say<T>,
) {
  const client = useQueryClient();
  const [error, setError] = useState("");
  const m = useMutation({
    meta: { quiet: !!say },
    onMutate: () => {
      if (say) toast.loading(say.doing, NOTICE);
    },
    mutationFn: async (d: T) => {
      try {
        await action(d);
        return "";
      } catch (e) {
        return e instanceof Error ? e.message : "Không lưu được.";
      }
    },
    onSuccess: async (err, d) => {
      setError(err);
      if (err) {
        if (say) toast.error(err, { ...NOTICE, duration: 8000 });
        return;
      }
      if (say) {
        const undo = say.undo?.(d);
        toast.success(say.done(d), {
          ...NOTICE,
          duration: undo ? 6000 : 4000,
          action: undo && { label: "Hoàn tác", onClick: undo },
        });
      }
      await Promise.all(keys.map((k) => client.invalidateQueries({ queryKey: [k] })));
      onDone?.();
    },
  });
  return { ...m, run: m.mutate, pending: m.isPending, error };
}
