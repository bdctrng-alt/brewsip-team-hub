import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, renderHook, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

const m = vi.hoisted(() => ({
  call: vi.fn(),
  navigate: vi.fn(),
  setStore: vi.fn(),
}));
vi.mock("@tanstack/react-start", () => ({
  useServerFn: (f: unknown) => (a: unknown) => m.call(f, a),
}));
vi.mock("@tanstack/react-router", () => ({ useNavigate: () => m.navigate }));
vi.mock("@/lib/inbox.functions", () => ({ getInbox: "inbox" }));
vi.mock("@/lib/payroll.functions", () => ({ getPayrollMonth: "pay", getAdvanceList: "advance" }));
vi.mock("@/lib/bonus-sheet.functions", () => ({ getBonusMonth: "bonus" }));
vi.mock("@/lib/revenue.functions", () => ({ getRevenueMonth: "revenue" }));
vi.mock("@/lib/stock.functions", () => ({ seenNoCount: "seen" }));
vi.mock("@/lib/performance", async (original) => ({
  ...(await original<object>()),
  localDate: () => "2027-01-03",
}));
vi.mock("@/components/AuthProvider", () => ({ useAuth: () => ({ access: { userId: "u" } }) }));
vi.mock("@/components/StoreContext", () => ({
  useStore: () => ({ store: "tp", setStore: m.setStore }),
}));
import { InboxButton } from "@/components/ApprovalInbox";
import { usePageRun } from "@/lib/reopen";
import { isJumping, jumpTo } from "@/lib/jump";
import { INBOX, monthsToLook, noCountDate, type InboxKind } from "@/lib/inbox";

const mark = (id: string, key: string) => {
  const el = document.createElement("div");
  el.id = id;
  el.dataset["jump"] = key;
  el.scrollIntoView = vi.fn();
  document.body.append(el);
  return el;
};

describe("jumpTo", () => {
  beforeEach(() => void vi.useFakeTimers());
  afterEach(() => {
    vi.runAllTimers();
    vi.useRealTimers();
    document.body.innerHTML = "";
  });

  it("waits for the card to load, scrolls to it, and removes the outline later", () => {
    jumpTo("a1");
    vi.advanceTimersByTime(3000);
    mark("other", "a2");
    const el = mark("card", "a1 a9");
    vi.advanceTimersByTime(200);
    expect(el.scrollIntoView).toHaveBeenCalledTimes(1);
    expect(el).toHaveAttribute("data-jumped");
    expect(document.getElementById("other")).not.toHaveAttribute("data-jumped");
    vi.advanceTimersByTime(10_000);
    expect(el).not.toHaveAttribute("data-jumped");
    expect(isJumping("a1")).toBe(false);
  });
  it("stops holding the place once the person scrolls", () => {
    const el = mark("card", "a1");
    jumpTo("a1");
    vi.advanceTimersByTime(200);
    window.dispatchEvent(new Event("wheel"));
    el.getBoundingClientRect = () => ({ top: 500 }) as DOMRect;
    vi.advanceTimersByTime(500);
    expect(el.scrollIntoView).toHaveBeenCalledTimes(1);
  });
  it("outlines only the newest one", () => {
    const list = mark("list", "attendance");
    const card = mark("card", "a1");
    jumpTo("attendance");
    vi.advanceTimersByTime(3000);
    jumpTo("a1");
    vi.advanceTimersByTime(4500);
    expect(list).not.toHaveAttribute("data-jumped");
    expect(card).toHaveAttribute("data-jumped");
  });
  it("gives up when the thing is no longer there", () => {
    jumpTo("gone");
    vi.advanceTimersByTime(16_000);
    expect(isJumping("gone")).toBe(false);
  });
});

describe("Tổng quan → the thing to handle", () => {
  const open = async (item: { kind: InboxKind; [k: string]: unknown }) => {
    const LABEL = INBOX[item.kind].label;
    m.call.mockImplementation((f: string, a: { data: { month: string } }) => {
      if (f === "inbox") return Promise.resolve([item]);
      if (f === "pay")
        return a.data.month > "2027-01"
          ? Promise.reject(new Error("Tháng này chưa bắt đầu"))
          : Promise.resolve({ sheet: a.data.month === "2026-12" ? { status: "submitted" } : null });
      return Promise.resolve([]);
    });
    render(
      <QueryClientProvider client={new QueryClient()}>
        <InboxButton />
      </QueryClientProvider>,
    );
    fireEvent.click(await screen.findByRole("button", { name: "Việc cần bạn duyệt: 1" }));
    fireEvent.click(await screen.findByRole("button", { name: new RegExp(LABEL) }));
    await waitFor(() => expect(m.navigate).toHaveBeenCalled());
  };
  beforeEach(() => {
    m.navigate.mockReset();
    m.setStore.mockReset();
  });

  it("opens the month and store of the waiting payroll, not this month", async () => {
    await open({ kind: "payroll", store_id: "cl", store_name: "Cát Linh", count: 1 });
    expect(m.navigate).toHaveBeenCalledWith({ href: "/bang-luong?month=2026-12" });
    expect(m.setStore).toHaveBeenCalledWith("cl");
    expect(isJumping("payroll")).toBe(true);
  });
  it("opens the evening nobody counted", async () => {
    await open({
      kind: "no_count",
      store_id: "tp",
      store_name: "TP",
      count: 1,
      note: "Tối 31/12: Khải ra ca 22:34",
    });
    expect(m.navigate).toHaveBeenCalledWith({ href: "/kho?tab=hom-nay&date=2026-12-31" });
    expect(m.setStore).not.toHaveBeenCalled();
  });
  it("Đã biết puts the evening away without opening the page (SQL 107)", async () => {
    let items = [
      { kind: "no_count", store_id: "tp", store_name: "TP", count: 1, days: ["2026-12-31"] },
    ];
    m.call.mockImplementation((f: string) => {
      if (f === "seen") items = [];
      return Promise.resolve(f === "inbox" ? items : { ok: true });
    });
    render(
      <QueryClientProvider client={new QueryClient()}>
        <InboxButton />
      </QueryClientProvider>,
    );
    fireEvent.click(await screen.findByRole("button", { name: "Việc cần bạn duyệt: 1" }));
    fireEvent.click(await screen.findByRole("button", { name: "Đã biết" }));
    expect(await screen.findByText("Không còn việc nào chờ bạn duyệt.")).toBeInTheDocument();
    expect(m.call).toHaveBeenCalledWith("seen", { data: { store: "tp", days: ["2026-12-31"] } });
    expect(m.navigate).not.toHaveBeenCalled();
  });
  it("on the page it is already about, the page starts over; from another page it does not", async () => {
    const run = renderHook(() => usePageRun());
    const item = { kind: "violation" as const, store_id: "tp", store_name: "TP", count: 1 };
    await open(item);
    await waitFor(() => expect(isJumping("violation")).toBe(true));
    expect(run.result.current).toBe(0);
    cleanup();
    const again = renderHook(() => usePageRun());
    window.history.pushState({}, "", "/vi-pham?tab=rules");
    await open(item);
    await waitFor(() => expect(again.result.current).toBe(1));
    window.history.pushState({}, "", "/");
  });
  it("no month or date when there is nothing to say", () => {
    expect(noCountDate("Tối nay: Khải ra ca 22:34", "2026-12-26")).toBe("");
    expect(noCountDate("Tối 25/12: Khải ra ca 22:34", "2026-12-26")).toBe("2026-12-25");
    expect(monthsToLook("2026-12")).toEqual([
      "2026-09",
      "2026-10",
      "2026-11",
      "2026-12",
      "2027-01",
      "2027-02",
    ]);
  });
  it("every kind of notice has a place marked on its page", () => {
    const source = Object.values(
      import.meta.glob(["/src/components/*.tsx", "/src/routes/_authenticated/*.tsx"], {
        query: "?raw",
        import: "default",
        eager: true,
      }) as Record<string, string>,
    )
      .flatMap((s) => [...s.matchAll(/data-jump=(?:"([^"]+)"|\{([^}]+)\})/g)])
      .map((x) => x[1] ?? x[2])
      .join(" ");
    for (const kind of Object.keys(INBOX) as InboxKind[])
      expect(source).toMatch(new RegExp(`\\b${kind}\\b`));
  });
});
