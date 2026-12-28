import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { MorningCount, MorningResult } from "@/components/StockMorning";
import { looseItems, morningDue, morningText, type Item, type StockDay } from "@/lib/stock";

const run = vi.fn();
vi.mock("@/components/useSave", () => ({
  useSave: () => ({ run, pending: false, error: "" }),
}));
vi.mock("@tanstack/react-start", async (original) => ({
  ...(await original<object>()),
  useServerFn: (f: unknown) => f,
}));

const cup = { id: "m", name: "Cốc nhựa M", unit: "dây", sub_unit: "cái", tare: null } as Item;
const day = (sent: NonNullable<StockDay["morning"]>["sent"] = null, open = true) =>
  ({
    items: [cup, { ...cup, id: "x", name: "Sữa" }],
    morning: { open, items: ["m"], sent },
  }) as StockDay;
const show = (d: StockDay) => render(<MorningCount store="s" d={d} m={d.morning!} />);
afterEach(() => {
  cleanup();
  run.mockClear();
});

describe("loose cups in the morning", () => {
  it("asks only the cups, in single pieces", () => {
    expect(looseItems(day()).map((i) => [i.name, i.unit, i.sub_unit])).toEqual([
      ["Cốc nhựa M", "cái", null],
    ]);
    expect(morningDue(day())).toBe(true);
    expect(morningDue(day(null, false))).toBe(false);
    expect(morningDue({})).toBe(false);
  });
  it("a blank box is not sent as 0", () => {
    show(day());
    fireEvent.click(screen.getByText("Gửi số cốc"));
    expect(run).not.toHaveBeenCalled();
    fireEvent.change(screen.getByLabelText("Cốc nhựa M, cái"), { target: { value: "28" } });
    fireEvent.click(screen.getByText("Gửi số cốc"));
    expect(run).toHaveBeenCalledWith({ m: 28 });
  });
  it("after sending, a colleague sees who and when, no number", () => {
    show(day({ at: "2026-12-29T00:05:00Z", by: "Linh", redo: false, mine: null }));
    expect(screen.getByText(/Linh gửi lúc 07:05/)).toBeTruthy();
    expect(screen.queryByRole("button")).toBeNull();
  });
  it("says khớp, thiếu, dư", () => {
    const t = (diff: number | null) => morningText({ diff, sub_unit: "cái" });
    expect([t(0), t(-7), t(3), t(null)]).toEqual([
      "Khớp",
      "Thiếu 7 cái",
      "Dư 3 cái",
      "Không có số để so",
    ]);
  });
  it("the manager sees both names and the numbers", () => {
    render(
      <MorningResult
        date="2026-12-29"
        today
        r={{
          at: "2026-12-29T00:05:00Z",
          by: "Linh",
          evening_at: "2026-12-28T15:40:00Z",
          evening_by: "Khải",
          lines: [
            {
              item_id: "m",
              item: "Cốc nhựa M",
              sub_unit: "cái",
              morning: 30,
              evening: 40,
              gone: 3,
              diff: -7,
            },
          ],
        }}
      />,
    );
    expect(screen.getByText(/Sáng: Linh, 07:05\. Tối 28\/12: Khải, 22:40\./)).toBeTruthy();
    expect(screen.getByText("Tối còn 40, đã ghi bỏ 3, sáng đếm 30")).toBeTruthy();
    expect(screen.getByText("Thiếu 7 cái")).toBeTruthy();
  });
});
