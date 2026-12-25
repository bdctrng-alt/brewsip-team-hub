import { fireEvent, render, screen, within } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { CountLeft, CountUsed } from "@/components/StockResult";
import type { Line, StockReport } from "@/lib/stock";

const line = (item: string, area: string, qty: number, more: Partial<Line> = {}): Line => ({
  item_id: item,
  item,
  kind: "bought",
  area,
  qty,
  sub: 0,
  tare: 0,
  unit: "hộp",
  sub_unit: null,
  total: qty,
  used: null,
  days: null,
  came: null,
  gone: null,
  usual: null,
  odd: null,
  per: null,
  made_only: false,
  recipe: null,
  ...more,
});
const report = (lines: Line[]): StockReport => ({
  date: "2026-12-25",
  count_id: "c1",
  counted_at: "2026-12-25T15:22:30Z",
  counted_by: "Lan",
  last_count: null,
  lines,
  need: [],
  outs: [],
  changes: [],
});

describe("Kết quả kiểm hàng", () => {
  const first = report([
    line("Sữa tươi", "Tủ mát", 15),
    line("Base", "Tủ mát", 0),
    line("Trà nhài", "Quầy pha", 3, { unit: "gói", sub_unit: "g", sub: 523, total: null }),
  ]);
  it("shows what is left, one place at a time, and opens an item to correct it", () => {
    const fix = vi.fn();
    render(<CountLeft r={first} today onFix={fix} onReopen={vi.fn()} onDate={vi.fn()} />);
    const card = within(screen.getByRole("region", { name: "Kiểm hàng: còn lại" }));
    expect(card.getByRole("button", { name: /^Sửa Sữa tươi/ }).textContent).toBe("Sữa tươi15 hộp");
    expect(card.getByRole("button", { name: /^Sửa Base/ }).textContent).toBe("BaseHết");
    expect(card.queryByText("Trà nhài")).toBeNull();
    fireEvent.click(card.getByRole("button", { name: "Quầy pha (1)" }));
    fireEvent.click(card.getByRole("button", { name: /^Sửa Trà nhài/ }));
    expect(fix).toHaveBeenCalledWith(first.lines[2], "c1");
  });
  it("says why the first count has nothing used yet", () => {
    render(<CountUsed r={first} today />);
    expect(screen.getByText(/lần kiểm đầu tiên/)).toBeTruthy();
    expect(screen.getByText(/Chưa tính được Trà nhài/).textContent).toContain(
      "1 gói bằng bao nhiêu g",
    );
  });
  it("puts the odd ones first and leaves out what was not touched", () => {
    const r = report([
      line("Rich", "Tủ mát", 5, { used: 2, days: 1 }),
      line("Mật ong", "Chỗ để đồ", 3, { used: 0, days: 1 }),
      line("Sữa tươi", "Tủ mát", 7, { used: 18, days: 1, odd: "much", usual: 4 }),
    ]);
    const { container } = render(<CountUsed r={r} today />);
    expect([...container.querySelectorAll("li")].map((x) => x.textContent)).toEqual([
      "Sữa tươi18 hộpMọi khi khoảng 4 hộp",
      "Rich2 hộp",
    ]);
  });
});
