import { keyBytes } from "./push";

/** This phone's own address for notices, as the browser holds it. */
export async function currentSubscription() {
  if (typeof navigator === "undefined" || !("serviceWorker" in navigator)) return null;
  const reg = await navigator.serviceWorker.getRegistration("/");
  return (await reg?.pushManager?.getSubscription()) ?? null;
}
export function phoneOf(sub: PushSubscription) {
  const { keys } = sub.toJSON();
  return {
    endpoint: sub.endpoint,
    p256dh: keys?.["p256dh"] ?? "",
    auth: keys?.["auth"] ?? "",
    agent: navigator.userAgent.slice(0, 300),
  };
}
/** Asks the phone's permission; has to be called straight from a tap. */
export async function subscribe(key: string) {
  if ((await Notification.requestPermission()) !== "granted") return null;
  await navigator.serviceWorker.register("/sw.js");
  const reg = await navigator.serviceWorker.ready;
  return (
    (await reg.pushManager.getSubscription()) ??
    (await reg.pushManager.subscribe({
      userVisibleOnly: true,
      applicationServerKey: keyBytes(key),
    }))
  );
}
