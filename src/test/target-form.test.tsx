import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { poolFromRate, rateFromPool, suggestedRate, tierRevenue } from "@/lib/revenue";

const run = vi.fn();
vi.mock("@/components/useSave", () => ({ useSave: () => ({ run, error: "", pending: false }) }));
vi.mock("@tanstack/react-start", async (original) => ({
  ...(await original<typeof import("@tanstack/react-start")>()),
  useServerFn: (f: unknown) => f,
}));
import { TargetForm } from "@/components/RevenueBonus";

afterEach(() => {
  cleanup();
  run.mockClear();
});
const type = (el: HTMLElement, value: string) => fireEvent.change(el, { target: { value } });
const show = (initial: Parameters<typeof TargetForm>[0]["initial"] = null) =>
  render(<TargetForm store="s" month="2027-01" initial={initial} owner onDone={() => {}} />);

describe("bonus tiers on the target form", () => {
  it("works out revenue and money per tier", () => {
    expect(tierRevenue(250_000_000, 90)).toBe(225_000_000);
    expect(poolFromRate(2_000_000, 90)).toBe(1_800_000);
    expect(rateFromPool(2_000_000, 1_500_000)).toBe(75);
    expect([90, 100, 120, NaN].map(suggestedRate)).toEqual([90, 100, 100, null]);
  });
  it("shows revenue and proportional money of each tier while typing the target", () => {
    show();
    type(screen.getByLabelText(/Mục tiêu doanh thu tháng/), "250000000");
    for (const t of ["= 225.000.000 đ", "= 250.000.000 đ", "= 300.000.000 đ", "= 1.800.000 đ"])
      expect(screen.getByText(t)).toBeTruthy();
    expect(screen.getAllByText("= 2.000.000 đ")).toHaveLength(2);
    fireEvent.click(screen.getByText("Lưu chỉ tiêu"));
    expect(run.mock.calls[0]?.[0].tiers).toEqual([
      { percent: 90, pool: 1_800_000 },
      { percent: 100, pool: 2_000_000 },
      { percent: 120, pool: 2_000_000 },
    ]);
  });
  it("the suggestion follows the tier until the % is typed by hand", () => {
    show({ target: 250_000_000, tiers: [{ percent: 90, pool: 0 }] });
    type(screen.getByLabelText("Đạt (% mục tiêu)"), "80");
    expect(screen.getByText("= 1.600.000 đ")).toBeTruthy();
    type(screen.getByLabelText("Thưởng (%)"), "62,5");
    type(screen.getByLabelText("Đạt (% mục tiêu)"), "85");
    expect(screen.getByText("= 1.250.000 đ")).toBeTruthy();
  });
  it("refuses more than the ceiling", () => {
    show({ target: 250_000_000, tiers: [{ percent: 100, pool: 0 }] });
    type(screen.getByLabelText("Thưởng (%)"), "120");
    expect(screen.getByText("Tối đa 2.000.000 đ")).toBeTruthy();
    fireEvent.click(screen.getByText("Lưu chỉ tiêu"));
    expect(run).not.toHaveBeenCalled();
  });
  it("keeps saved amounts, also when switching the way of typing", () => {
    show({ target: 200_000_000, tiers: [{ percent: 90, pool: 1_333_333 }] });
    const amount = () => screen.getByLabelText("Thưởng (đồng)") as HTMLInputElement;
    expect(amount().value).toBe("1.333.333");
    type(amount(), "1500000");
    expect(screen.getByText("≈ 75%")).toBeTruthy();
    fireEvent.click(screen.getByText("Theo % của 2.000.000 đ"));
    expect((screen.getByLabelText("Thưởng (%)") as HTMLInputElement).value).toBe("75");
    fireEvent.click(screen.getByText("Tự nhập số tiền"));
    expect(amount().value).toBe("1.500.000");
  });
});
