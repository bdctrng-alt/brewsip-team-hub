import { z } from "zod";
import { INBOX, type InboxKind } from "./inbox";

/** Notices on the phone (SQL 95). The kinds a person can switch off, in the order they are shown. */
export const PUSH_GROUPS = {
  punch: { label: "Vào ca, ra ca", hint: "Mỗi lần nhân viên quét mã ở quầy" },
  stock: { label: "Kiểm hàng xong", hint: "Ai gửi, mấy món cần đặt thêm" },
  violation: { label: "Vi phạm", hint: "Biên bản mới, nhân viên giải trình" },
  revenue: { label: "Đạt mục tiêu doanh thu", hint: "Theo ca và theo tháng" },
  approve: {
    label: "Việc cần bạn duyệt",
    hint: "Xin nghỉ, đổi ca, tăng ca, ứng lương, bảng lương…",
  },
  schedule: {
    label: "Lịch làm và nhắc ca",
    hint: "Có lịch mới, lịch đổi, hạn đăng ký ca, sắp vào ca, quên ra ca",
  },
  mine: {
    label: "Việc của riêng bạn",
    hint: "Đổi ca, làm hộ, vi phạm, ứng lương, phiếu lương, bài đào tạo",
  },
} as const;
export type PushGroup = keyof typeof PUSH_GROUPS;
export type PushState = {
  key: string | null;
  on: boolean;
  devices: number;
  off: PushGroup[];
  groups: PushGroup[];
};

/** Where a tapped notice leads. It comes from outside the page (sw.js), so it is checked. */
const target = z.object({
  url: z.string().regex(/^\/(?![/\\])/),
  store: z.uuid().optional().catch(undefined),
  jump: z
    .string()
    .regex(/^[\w-]+$/)
    .optional()
    .catch(undefined),
  kind: z
    .custom<InboxKind>((k) => typeof k === "string" && Object.hasOwn(INBOX, k))
    .optional()
    .catch(undefined),
  note: z.string().optional().catch(undefined),
});
export type PushTarget = z.infer<typeof target>;
export function readTarget(value: unknown): PushTarget | null {
  const r = target.safeParse(value);
  return r.success ? r.data : null;
}
export function targetFromHash(hash: string): PushTarget | null {
  const m = /^#?tb=(.+)$/.exec(hash);
  if (!m) return null;
  try {
    return readTarget(JSON.parse(decodeURIComponent(m[1]!)));
  } catch {
    return null;
  }
}

export type PushSupport = "ok" | "ios-install" | "ios-old" | "none";
/** iPhone only has notices inside the app added to the home screen (iOS 16.4 and later). */
export function pushSupport(
  w: {
    PushManager?: unknown;
    Notification?: unknown;
    matchMedia?: (q: string) => { matches: boolean };
  },
  nav: {
    userAgent: string;
    maxTouchPoints?: number;
    serviceWorker?: unknown;
    standalone?: boolean;
  },
): PushSupport {
  if (w.PushManager && w.Notification && nav.serviceWorker) return "ok";
  const ios =
    /iPhone|iPad|iPod/.test(nav.userAgent) ||
    (/Macintosh/.test(nav.userAgent) && (nav.maxTouchPoints ?? 0) > 1);
  if (!ios) return "none";
  const installed = nav.standalone || !!w.matchMedia?.("(display-mode: standalone)").matches;
  return installed ? "ios-old" : "ios-install";
}
export const keyBytes = (key: string) =>
  Uint8Array.from(atob(key.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));

/** "Để sau": ask again on Tổng quan after two weeks. */
const LATER = "brewsip.push.later";
const TWO_WEEKS = 14 * 86_400_000;
export function askedLater(now = Date.now()) {
  try {
    return now - Number(window.localStorage.getItem(LATER) ?? 0) < TWO_WEEKS;
  } catch {
    return false;
  }
}
export function askLater() {
  try {
    window.localStorage.setItem(LATER, String(Date.now()));
  } catch {
    // Private mode: it simply asks again next time.
  }
}
