import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({ send: vi.fn() }));
vi.mock("@/components/AuthProvider", () => ({ useAuth: () => ({ access: { userId: "u" } }) }));
vi.mock("@tanstack/react-start", async (orig) => ({
  ...(await orig<object>()),
  useServerFn: () => h.send,
}));
import { StockCount } from "@/components/StockCount";
import type { Item, StockDay } from "@/lib/stock";

const item = (id: string, name: string) =>
  ({
    id,
    name,
    kind: "bought",
    area: "Kệ",
    unit: "chai",
    sub_unit: null,
    tare: null,
    due: true,
    counted: true,
    is_active: true,
  }) as unknown as Item;
const day = {
  today: "2026-12-30",
  count_day: "2026-12-30",
  count: null,
  must_punch: false,
  moves: [],
  items: [item("a", "Siro đào"), item("b", "Siro vải"), item("c", "Sữa tươi")],
} as unknown as StockDay;
const box = (name: string) => screen.queryByLabelText(`${name}, chai`) as HTMLInputElement | null;
const type = (el: HTMLElement, value: string) => fireEvent.change(el, { target: { value } });

describe("search while counting", () => {
  beforeEach(() => {
    cleanup();
    localStorage.clear();
    Element.prototype.scrollIntoView = vi.fn();
    h.send.mockReset().mockResolvedValue({ ok: true });
    render(
      <QueryClientProvider client={new QueryClient()}>
        <StockCount store="s" d={day} onLate={() => {}} />
      </QueryClientProvider>,
    );
  });
  const search = () => screen.getByLabelText("Tìm món để kiểm");

  it("finds without accents and says so when nothing matches", () => {
    type(search(), "dao");
    expect([!!box("Siro đào"), !!box("Siro vải"), !!box("Sữa tươi")]).toEqual([true, false, false]);
    type(search(), "xyz");
    screen.getByText(/Không có món nào/);
    fireEvent.click(screen.getByText("Xóa"));
    expect(box("Sữa tươi")).toBeTruthy();
  });
  it("Enter goes to the match, then back to the search", () => {
    type(search(), "dao");
    search().focus();
    fireEvent.keyDown(search(), { key: "Enter" });
    expect(document.activeElement).toBe(box("Siro đào"));
    fireEvent.keyDown(box("Siro đào")!, { key: "Enter" });
    expect(document.activeElement).toBe(search());
  });
  it("sends numbers of items the search hides", async () => {
    type(box("Sữa tươi")!, "4");
    type(search(), "dao");
    type(box("Siro đào")!, "2");
    fireEvent.click(screen.getByText("Gửi (2/3 món)"));
    await vi.waitFor(() => expect(h.send).toHaveBeenCalled());
    expect(Object.keys(h.send.mock.calls[0]![0].data.lines).sort()).toEqual(["a", "c"]);
  });
  it("shows a wrong number again when sending", () => {
    type(box("Sữa tươi")!, "abc");
    type(search(), "dao");
    fireEvent.click(screen.getByRole("button", { name: /^Gửi/ }));
    expect(box("Sữa tươi")).toBeTruthy();
    expect(h.send).not.toHaveBeenCalled();
  });
});
