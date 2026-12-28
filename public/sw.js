// Notices on the phone (SQL 95). No caching: the app itself always comes from the network.
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (e) => e.waitUntil(self.clients.claim()));

self.addEventListener("push", (event) => {
  let m = {};
  try {
    m = event.data.json();
  } catch {
    // An unreadable message still has to show something, or iPhone switches notices off.
  }
  event.waitUntil(
    self.registration.showNotification(m.title || "Brewsip", {
      body: m.body || "Bấm để mở app.",
      icon: "/icons/icon-192.png",
      badge: "/icons/badge.png",
      tag: m.tag,
      renotify: !!m.tag,
      data: m,
    }),
  );
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const m = event.notification.data || {};
  const url = typeof m.url === "string" && /^\/(?!\/)/.test(m.url) ? m.url : "/";
  const go = { url, store: m.store, jump: m.jump, kind: m.kind, note: m.note };
  event.waitUntil(
    (async () => {
      const open = await self.clients.matchAll({ type: "window" });
      // An open app moves by itself (AppShell answers); pages outside it, such as login, do not.
      for (const c of open) {
        if (
          /^\/(kiosk|login|accept-invite|reset-password|forgot-password|doi-mat-khau)/.test(
            new URL(c.url).pathname,
          )
        )
          continue;
        try {
          await c.focus();
          c.postMessage({ type: "brewsip-open", go });
          return;
        } catch {
          // Not allowed to come to the front: open a window instead.
        }
      }
      await self.clients.openWindow(`${url}#tb=${encodeURIComponent(JSON.stringify(go))}`);
    })(),
  );
});
