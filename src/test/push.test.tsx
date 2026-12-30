import { beforeEach, describe, expect, it, vi } from "vitest";
import { readFileSync } from "node:fs";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

const m = vi.hoisted(() => ({
  call: vi.fn(),
  navigate: vi.fn(),
  setStore: vi.fn(),
  jump: vi.fn(),
  sub: vi.fn(),
  subscribe: vi.fn(),
}));
vi.mock("@tanstack/react-start", () => ({
  useServerFn: (f: unknown) => (a: unknown) => m.call(f, a),
}));
vi.mock("@tanstack/react-router", () => ({
  useNavigate: () => m.navigate,
  Link: ({ children }: { children: unknown }) => children,
}));
vi.mock("@/lib/push.functions", () => ({
  getPushState: "state",
  savePush: "save",
  removePush: "remove",
}));
vi.mock("@/lib/push-phone", () => ({
  currentSubscription: m.sub,
  subscribe: m.subscribe,
  phoneOf: (s: { endpoint: string }) => ({ endpoint: s.endpoint }),
}));
vi.mock("@/lib/jump", () => ({ jumpTo: m.jump }));
vi.mock("@/lib/inbox.functions", () => ({ getInbox: "inbox" }));
vi.mock("@/lib/stock.functions", () => ({ seenNoCount: "seen" }));
vi.mock("@/lib/payroll.functions", () => ({ getPayrollMonth: "pay", getAdvanceList: "advance" }));
vi.mock("@/lib/bonus-sheet.functions", () => ({ getBonusMonth: "bonus" }));
vi.mock("@/lib/revenue.functions", () => ({ getRevenueMonth: "revenue" }));
const CL = "ab1515fc-40b0-4f32-b772-d93fdaa2acb6";
vi.mock("@/components/AuthProvider", () => ({
  useAuth: () => ({ access: { userId: "u", stores: [{ id: CL }] } }),
}));
vi.mock("@/components/StoreContext", () => ({
  useStore: () => ({ store: "tp", setStore: m.setStore }),
}));
import { PushLanding, PushPrompt } from "@/components/PushNotices";
import { INBOX } from "@/lib/inbox";
import { keyBytes, pushSupport, readTarget, targetFromHash } from "@/lib/push";

const hash = (o: object) => `#tb=${encodeURIComponent(JSON.stringify(o))}`;
const show = (ui: React.ReactNode) =>
  render(<QueryClientProvider client={new QueryClient()}>{ui}</QueryClientProvider>);

describe("where a notice leads", () => {
  it("only inside the app", () => {
    for (const url of ["https://evil.example", "//evil.example", "/\\evil.example", "javascript:x"])
      expect(readTarget({ url })).toBeNull();
    expect(readTarget({ url: "/kho?tab=hom-nay", jump: 'x"]' })).toEqual({
      url: "/kho?tab=hom-nay",
    });
    expect(readTarget({ url: "/", kind: "toString" })?.kind).toBeUndefined();
  });
  it("reads what sw.js wrote, and nothing else", () => {
    expect(targetFromHash(hash({ url: "/cham-cong", store: CL }))).toEqual({
      url: "/cham-cong",
      store: CL,
    });
    expect(targetFromHash("#tb=%")).toBeNull();
    expect(targetFromHash("#access_token=1&type=recovery")).toBeNull();
  });
  it("SQL 95 names only cards that exist and every kind of the inbox", () => {
    // 96b adds shift_revenue, 99 cup_diff, to the same list.
    const sql =
      readFileSync(".lovable/reviews/v1/95-push-notices.draft.sql", "utf8") +
      readFileSync(".lovable/reviews/v1/96b-shift-revenue-approval.draft.sql", "utf8") +
      readFileSync(".lovable/reviews/v1/99-morning-cups.draft.sql", "utf8");
    for (const k of Object.keys(INBOX))
      if (!["violation", "shift_request"].includes(k)) expect(sql).toContain(`WHEN '${k}' THEN`);
  });
});

describe("which phones", () => {
  const iphone = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)";
  it("iPhone has to add the app to the home screen first", () => {
    expect(pushSupport({}, { userAgent: iphone })).toBe("ios-install");
    expect(pushSupport({}, { userAgent: iphone, standalone: true })).toBe("ios-old");
    expect(pushSupport({}, { userAgent: "Macintosh", maxTouchPoints: 5 })).toBe("ios-install");
    expect(pushSupport({}, { userAgent: "Android" })).toBe("none");
    expect(
      pushSupport({ PushManager: 1, Notification: 1 }, { userAgent: iphone, serviceWorker: 1 }),
    ).toBe("ok");
  });
  it("reads the server's key", () => expect([...keyBytes("AQID_-8")]).toEqual([1, 2, 3, 255, 239]));
});

describe("PushLanding", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    m.sub.mockResolvedValue(null);
    m.call.mockResolvedValue(null);
    window.location.hash = "";
  });
  it("opens the store and the card of the notice", () => {
    window.location.hash = hash({ url: "/lich-lam?tab=xin-nghi", store: CL, jump: "shift_cover" });
    show(<PushLanding />);
    expect(m.setStore).toHaveBeenCalledWith(CL);
    expect(m.navigate).toHaveBeenCalledWith({ href: "/lich-lam?tab=xin-nghi" });
    expect(m.jump).toHaveBeenCalledWith("shift_cover");
  });
  it("a line of Việc cần bạn duyệt opens like a tap on that line", async () => {
    window.location.hash = hash({ url: "/", store: CL, kind: "raise" });
    show(<PushLanding />);
    await waitFor(() => expect(m.navigate).toHaveBeenCalledWith({ href: INBOX.raise.href }));
    expect(m.jump).toHaveBeenCalledWith("raise");
  });
  it("a phone that is on follows who signed in", async () => {
    m.sub.mockResolvedValue({ endpoint: "https://x" });
    show(<PushLanding />);
    await waitFor(() =>
      expect(m.call).toHaveBeenCalledWith("save", { data: { endpoint: "https://x" } }),
    );
  });
});

describe("PushPrompt", () => {
  const state = { key: "AQID", on: false, devices: 0, off: [], groups: ["mine"] };
  beforeEach(() => {
    vi.clearAllMocks();
    window.localStorage.clear();
    m.sub.mockResolvedValue(null);
    vi.stubGlobal("PushManager", class {});
    vi.stubGlobal("Notification", { permission: "default" });
    Object.defineProperty(navigator, "serviceWorker", { value: {}, configurable: true });
  });
  it("switches this phone on", async () => {
    m.call.mockImplementation(async (f) => (f === "state" ? state : undefined));
    m.subscribe.mockResolvedValue({ endpoint: "https://x" });
    show(<PushPrompt />);
    fireEvent.click(await screen.findByRole("button", { name: "Bật thông báo" }));
    await waitFor(() =>
      expect(m.call).toHaveBeenCalledWith("save", { data: { endpoint: "https://x" } }),
    );
    expect(m.subscribe).toHaveBeenCalledWith("AQID");
  });
  it("Để sau hides it, also after a reload", async () => {
    m.call.mockResolvedValue(state);
    const { unmount } = show(<PushPrompt />);
    fireEvent.click(await screen.findByRole("button", { name: "Để sau" }));
    expect(screen.queryByText(/Nhận thông báo/)).toBeNull();
    unmount();
    show(<PushPrompt />);
    await waitFor(() => expect(m.call).toHaveBeenCalled());
    expect(screen.queryByText(/Nhận thông báo/)).toBeNull();
  });
  it("shows nothing before SQL 95 or once it is on", async () => {
    for (const s of [null, { ...state, on: true }]) {
      m.call.mockResolvedValue(s);
      const { unmount } = show(<PushPrompt />);
      await waitFor(() => expect(m.call).toHaveBeenCalled());
      expect(screen.queryByText(/Nhận thông báo/)).toBeNull();
      unmount();
    }
  });
});
