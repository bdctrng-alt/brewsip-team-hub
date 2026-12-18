import { createFileRoute } from "@tanstack/react-router";
import { useEffect, useRef, useState } from "react";
import { useServerFn } from "@tanstack/react-start";
import QRCode from "qrcode";
import { getKioskCode } from "@/lib/attendance.functions";
import { kioskDeviceKey, qrLink, type KioskCode } from "@/lib/attendance";
import { IS_STAGING_BUILD } from "@/lib/supabase-access";

// Counter screen (Owner 2026-12-17): opened on the store's phone/tablet from a secret link the
// Owner creates in Cài đặt. No login and no data: only the store name and a QR code that changes
// every 30 seconds. Revoking the link in Cài đặt stops it at once. The link only works on the
// first device that opened it (SQL 21); the Owner can unlock it in Cài đặt when the device changes.
export const Route = createFileRoute("/kiosk/$token")({
  ssr: false,
  head: () => ({
    meta: [
      { title: "Chấm công — Brewsip" },
      { name: "robots", content: "noindex, nofollow" },
      { name: "referrer", content: "no-referrer" },
    ],
  }),
  component: Kiosk,
});

function Kiosk() {
  const { token } = Route.useParams();
  const fetchCode = useServerFn(getKioskCode);
  const [data, setData] = useState<KioskCode | null>(null);
  const [error, setError] = useState("");
  const [left, setLeft] = useState(30);
  const [now, setNow] = useState(() => new Date());
  const canvas = useRef<HTMLCanvasElement>(null);

  useEffect(() => {
    let stop = false;
    let timer: ReturnType<typeof setTimeout>;
    let device = "";
    try {
      device = kioskDeviceKey(window.localStorage, crypto.getRandomValues(new Uint8Array(43)));
    } catch {
      setError("Trình duyệt này không lưu được khóa máy. Tắt chế độ ẩn danh rồi mở lại link.");
      return;
    }
    const load = async () => {
      try {
        const d = await fetchCode({ data: { token, device, staging: IS_STAGING_BUILD } });
        if (stop) return;
        setData(d);
        setError("");
        setLeft(d.seconds_left);
        // Fetch again just after the code changes.
        timer = setTimeout(load, (d.seconds_left + 1) * 1000);
      } catch (e) {
        if (stop) return;
        setError(e instanceof Error ? e.message : "Không tải được mã QR.");
        timer = setTimeout(load, 15000);
      }
    };
    void load();
    return () => {
      stop = true;
      clearTimeout(timer);
    };
  }, [fetchCode, token]);

  useEffect(() => {
    const t = setInterval(() => {
      setNow(new Date());
      setLeft((l) => Math.max(0, l - 1));
    }, 1000);
    return () => clearInterval(t);
  }, []);

  // Keep the counter screen on while the page is open (where the browser supports it).
  useEffect(() => {
    let lock: { release: () => Promise<void> } | null = null;
    const nav = navigator as Navigator & {
      wakeLock?: { request: (t: "screen") => Promise<{ release: () => Promise<void> }> };
    };
    const ask = () =>
      nav.wakeLock
        ?.request("screen")
        .then((l) => (lock = l))
        .catch(() => {});
    void ask();
    const onVis = () => document.visibilityState === "visible" && void ask();
    document.addEventListener("visibilitychange", onVis);
    return () => {
      document.removeEventListener("visibilitychange", onVis);
      void lock?.release().catch(() => {});
    };
  }, []);

  useEffect(() => {
    if (!data || !canvas.current) return;
    void QRCode.toCanvas(canvas.current, qrLink(window.location.origin, data.code), {
      width: Math.min(480, Math.floor(Math.min(window.innerWidth, window.innerHeight) * 0.7)),
      margin: 2,
      errorCorrectionLevel: "M",
    });
  }, [data]);

  const clock = new Intl.DateTimeFormat("vi-VN", {
    timeZone: "Asia/Ho_Chi_Minh",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
  }).format(now);
  return (
    <main className="flex min-h-screen flex-col items-center justify-center gap-4 bg-white p-6 text-center text-slate-900">
      <h1 className="text-2xl font-bold">Brewsip {data?.store_name ?? ""}</h1>
      <p className="text-lg">Mở camera điện thoại, quét mã để Vào ca / Ra ca</p>
      {error ? (
        <p
          role="alert"
          className="max-w-md rounded-lg border border-red-300 bg-red-50 p-4 text-red-800"
        >
          {error}
        </p>
      ) : (
        <canvas ref={canvas} aria-label="Mã QR chấm công" className="rounded-lg border" />
      )}
      <p className="text-4xl font-semibold tabular-nums">{clock}</p>
      {!error && data && <p className="text-sm text-slate-500">Mã mới sau {left} giây</p>}
      {data && <p className="text-xs text-slate-400">{data.device_name}</p>}
    </main>
  );
}
