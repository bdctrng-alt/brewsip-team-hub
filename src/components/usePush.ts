import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { pushSupport } from "@/lib/push";
import { currentSubscription, phoneOf, subscribe } from "@/lib/push-phone";
import { getPushState, removePush, savePush } from "@/lib/push.functions";
import { useAuth } from "./AuthProvider";

/** Is this phone switched on for the person signed in, and the two ways to change that. */
export function usePush() {
  const { access } = useAuth();
  const queryClient = useQueryClient();
  const stateFn = useServerFn(getPushState);
  const saveFn = useServerFn(savePush);
  const removeFn = useServerFn(removePush);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [blocked, setBlocked] = useState(
    () => typeof Notification !== "undefined" && Notification.permission === "denied",
  );
  const q = useQuery({
    queryKey: ["v1-push", access?.userId],
    queryFn: async () => {
      const sub = await currentSubscription();
      const state = await stateFn({ data: { endpoint: sub?.endpoint ?? null } });
      return { state, endpoint: sub?.endpoint ?? null };
    },
    enabled: !!access,
    retry: false,
  });
  const run = async (work: () => Promise<void>) => {
    setBusy(true);
    setError("");
    try {
      await work();
    } catch (e) {
      setError(
        e instanceof Error && /[À-ỹ]/.test(e.message)
          ? e.message
          : "Chưa làm được. Kiểm tra mạng rồi thử lại.",
      );
    } finally {
      setBusy(false);
      await queryClient.invalidateQueries({ queryKey: ["v1-push"] });
    }
  };
  const key = q.data?.state?.key;
  return {
    q,
    state: q.data?.state ?? null,
    endpoint: q.data?.endpoint ?? null,
    support: pushSupport(window as never, navigator as never),
    busy,
    error,
    blocked,
    turnOn: () =>
      run(async () => {
        if (!key) return;
        const sub = await subscribe(key);
        setBlocked(Notification.permission === "denied");
        if (sub) await saveFn({ data: phoneOf(sub) });
      }),
    turnOff: () =>
      run(async () => {
        const sub = await currentSubscription();
        if (!sub) return;
        await removeFn({ data: { endpoint: sub.endpoint } });
        await sub.unsubscribe();
      }),
  };
}
