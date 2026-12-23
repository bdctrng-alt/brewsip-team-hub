import { useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";

/**
 * Runs one save, keeps its error text and refreshes the lists in `keys` when it worked.
 * The mutation answers "" on success, which is what the "Đã lưu." notice looks for (saved-toast.ts).
 */
export function useSave<T>(
  action: (d: T) => Promise<unknown>,
  keys: string[],
  onDone?: () => void,
) {
  const client = useQueryClient();
  const [error, setError] = useState("");
  const m = useMutation({
    mutationFn: async (d: T) => {
      try {
        await action(d);
        return "";
      } catch (e) {
        return e instanceof Error ? e.message : "Không lưu được.";
      }
    },
    onSuccess: async (err) => {
      setError(err);
      if (err) return;
      await Promise.all(keys.map((k) => client.invalidateQueries({ queryKey: [k] })));
      onDone?.();
    },
  });
  return { ...m, run: m.mutate, pending: m.isPending, error };
}
