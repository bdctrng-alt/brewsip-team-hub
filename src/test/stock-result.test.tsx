import { fireEvent, render, screen, within } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { CountLeft, CountUsed } from "@/components/StockResult";
import { countCsv, type Line, type StockReport } from "@/lib/stock";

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
  it("shows what is left in one list and opens an item to correct it", () => {
    const fix = vi.fn();
    render(<CountLeft r={first} today onFix={fix} onReopen={vi.fn()} onDate={vi.fn()} />);
    const card = within(screen.getByRole("region", { name: "Kiểm hàng: còn lại" }));
    expect(card.getByRole("button", { name: /^Sửa Sữa tươi/ }).textContent).toBe("Sữa tươi15 hộp");
    expect(card.getByRole("button", { name: /^Sửa Base/ }).textContent).toBe("BaseHết");
    fireEvent.click(card.getByRole("button", { name: /^Sửa Trà nhài/ }));
    expect(fix).toHaveBeenCalledWith(first.lines[2], "c1");
  });
  it("starts short and opens the whole list with one tap", () => {
    const many = report(Array.from({ length: 67 }, (_, i) => line(`Món ${i + 1}`, "Tủ mát", 1)));
    const { container } = render(
      <CountLeft r={many} today onFix={vi.fn()} onReopen={vi.fn()} onDate={vi.fn()} />,
    );
    expect(container.querySelectorAll("li").length).toBe(10);
    fireEvent.click(screen.getByRole("button", { name: "Xem cả 67 món" }));
    expect(container.querySelectorAll("li").length).toBe(67);
  });
  it("shows cups as whole pieces once one dây has its number", () => {
    const cup = { unit: "dây", sub_unit: "cái", sub: 20 };
    const cups = report([
      line("Cốc M", "Kho", 3, { ...cup, per: 50, total: 3.4, used: 1.42 }),
      line("Cốc L", "Kho", 3, { ...cup, per: 50, total: 3.4, used: 0.02 }),
      line("Cốc giấy", "Kho", 3, { ...cup, total: null }),
      line("Matcha", "Kho", 1, { unit: "gói", sub_unit: "g", sub: 9, total: null }),
    ]);
    render(<CountLeft r={cups} today onFix={vi.fn()} onReopen={vi.fn()} onDate={vi.fn()} />);
    render(<CountUsed r={cups} today />);
    expect(screen.getByRole("button", { name: "Sửa Cốc M, còn 170 cái" }).textContent).toBe(
      "Cốc M3 dây + 20 cái170 cái",
    );
    expect(screen.getByRole("button", { name: "Sửa Cốc giấy, còn 3 dây + 20 cái" })).toBeTruthy();
    const used = screen.getByRole("region", { name: "Nguyên liệu đã dùng" });
    expect(used.textContent).toContain("Cốc M71 cái");
    expect(used.textContent).toContain("Cốc L1 cái");
    expect(used.textContent).toContain("1 dây bằng bao nhiêu cái, 1 gói bằng bao nhiêu g");
  });
  it("lists what was left blank apart, never as Hết", () => {
    const fix = vi.fn();
    const blank = { item_id: "r", item: "Rich", unit: "hộp", sub_unit: null, tare: 0 };
    const r = {
      ...report([
        line("Sữa tươi", "Tủ mát", 15, { used: 4, days: 1 }),
        line("Base", "Tủ mát", 2, { used: 3, days: 3 }),
      ]),
      missing: [blank],
    };
    render(<CountLeft r={r} today onFix={fix} onReopen={vi.fn()} onDate={vi.fn()} />);
    expect(screen.getByText(/2\/3 món/)).toBeTruthy();
    expect(screen.queryByText("Rich")).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Xem 1 món chưa kiểm" }));
    const row = screen.getByRole("button", { name: "Điền Rich" });
    expect(row.textContent).toBe("RichChưa kiểm");
    fireEvent.click(row);
    expect(fix).toHaveBeenCalledWith(blank, "c1");
    render(<CountUsed r={r} today />);
    const used = screen.getByRole("region", { name: "Nguyên liệu đã dùng" }).textContent;
    expect(used).toContain("Basetrong 3 ngày3 hộp");
    expect(used).toContain("Sữa tươi4 hộp");
    expect(countCsv(r)).toContain('"Rich";"hộp";"";"chưa kiểm"');
  });
  it("says why the first count has nothing used yet", () => {
    render(<CountUsed r={first} today />);
    expect(screen.getByText(/lần kiểm đầu tiên/)).toBeTruthy();
    expect(screen.getByText(/Chưa tính được Trà nhài/).textContent).toContain(
      "1 gói bằng bao nhiêu g",
    );
  });
  it("lists only what was used and how much, without judging it", () => {
    const r = report([
      line("Rich", "Tủ mát", 5, { used: 2, days: 1, recipe: 1, made_only: true }),
      line("Mật ong", "Chỗ để đồ", 3, { used: 0, days: 1 }),
      line("Cốc L", "Cốc và túi", 9, { used: -3, days: 1, odd: "more" }),
      line("Sữa tươi", "Tủ mát", 7, { used: 18, days: 1, odd: "much", usual: 4 }),
    ]);
    const { container } = render(<CountUsed r={r} today />);
    expect([...container.querySelectorAll("li")].map((x) => x.textContent)).toEqual([
      "Rich2 hộp",
      "Sữa tươi18 hộp",
    ]);
  });
});
