import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { MorningCount, MorningResult } from "@/components/StockMorning";
import {
  cupItems,
  morningDue,
  morningInput,
  morningText,
  type Item,
  type StockDay,
} from "@/lib/stock";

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

describe("cups in the morning", () => {
  it("asks only the cups, in full dây and single pieces", () => {
    expect(cupItems(day()).map((i) => [i.name, i.unit, i.sub_unit])).toEqual([
      ["Cốc nhựa M", "dây", "cái"],
    ]);
    expect(morningDue(day())).toBe(true);
    expect(morningDue(day(null, false))).toBe(false);
    expect(morningDue({})).toBe(false);
  });
  it("a blank box is not sent as 0, also the one for full dây", () => {
    show(day());
    fireEvent.click(screen.getByText("Gửi số cốc"));
    expect(run).not.toHaveBeenCalled();
    fireEvent.change(screen.getByLabelText("Cốc nhựa M, cái"), { target: { value: "28" } });
    fireEvent.click(screen.getByText("Gửi số cốc"));
    expect(run).not.toHaveBeenCalled();
    expect(screen.getByText("Gõ cả số dây và số cái, hết thì gõ 0")).toBeTruthy();
    fireEvent.change(screen.getByLabelText("Cốc nhựa M, dây"), { target: { value: "12" } });
    fireEvent.click(screen.getByText("Gửi số cốc"));
    expect(run).toHaveBeenCalledWith({ m: { qty: 12, sub: 28 } });
  });
  it("a page opened before the change may still send plain numbers", () => {
    const id = "7e5c5bba-1b38-4870-90c7-1668c4462229";
    const ok = (x: unknown) =>
      morningInput.safeParse({ id, store: id, lines: { [id]: x } }).success;
    expect([ok(5), ok({ qty: 1, sub: 0 }), ok({ qty: 1.5, sub: 0 }), ok({ qty: 1 })]).toEqual([
      true,
      true,
      false,
      false,
    ]);
  });
  it("the sender sees both numbers", () => {
    show(
      day({
        at: "2026-12-29T00:05:00Z",
        by: "Linh",
        redo: true,
        mine: { m: 28 },
        mine_qty: { m: 12 },
      }),
    );
    expect(screen.getByText("Cốc nhựa M: 12 dây + 28 cái")).toBeTruthy();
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
    const both = (diff_qty: number, diff: number) =>
      morningText({ diff, diff_qty, unit: "dây", sub_unit: "cái" });
    expect([both(0, 0), both(-1, 0), both(-1, 40)]).toEqual([
      "Khớp",
      "Thiếu 1 dây",
      "Thiếu 1 dây, dư 40 cái",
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
            {
              item_id: "l",
              item: "Cốc nhựa L",
              sub_unit: "cái",
              unit: "dây",
              morning: 5,
              morning_qty: 13,
              evening: 5,
              evening_qty: 12,
              gone: 0,
              gone_qty: 1,
              came: 0,
              came_qty: 3,
              diff: 0,
              diff_qty: -1,
            },
          ],
        }}
      />,
    );
    expect(screen.getByText(/Sáng: Linh, 07:05\. Tối 28\/12: Khải, 22:40\./)).toBeTruthy();
    expect(screen.getByText("Tối còn 40 cái lẻ, đã ghi bỏ 3 cái, sáng đếm 30 cái lẻ")).toBeTruthy();
    expect(screen.getByText("Thiếu 7 cái")).toBeTruthy();
    expect(
      screen.getByText(
        "Tối còn 12 dây + 5 cái, đã ghi bỏ 1 dây, nhập thêm 3 dây, sáng đếm 13 dây + 5 cái",
      ),
    ).toBeTruthy();
    expect(screen.getByText("Thiếu 1 dây")).toBeTruthy();
  });
});
