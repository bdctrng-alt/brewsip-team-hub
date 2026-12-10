import { describe, expect, it, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
const month = vi.hoisted(() => vi.fn());
vi.mock("@tanstack/react-start", () => ({
  useServerFn: (fn: unknown) => (fn === "month" ? month : vi.fn()),
}));
vi.mock("@/lib/revenue.functions", () => ({
  getRevenueMonth: "month",
  setRevenueTarget: "a",
  decideRevenueTarget: "b",
  setRevenueActual: "c",
  saveBonusSplit: "d",
  decideBonusSplit: "e",
}));
vi.mock("@/components/AuthProvider", () => ({
  useAuth: () => ({ access: { userId: "u", owner: true } }),
}));
import { RevenueBonus } from "@/components/RevenueBonus";

describe("revenue bonus section", () => {
  it("lists birthday bonuses for the month and formats money with dots", async () => {
    month.mockResolvedValue([
      {
        store_id: "s",
        store_name: "Thái Phiên",
        can_set: true,
        can_split: true,
        kpi: null,
        shares: [],
        staff: [
          { employee_id: "a", full_name: "An", position: "Barista", birthday: true, birth_day: 14 },
          { employee_id: "b", full_name: "Bình", position: "Barista", birthday: false },
        ],
      },
    ]);
    render(
      <QueryClientProvider client={new QueryClient()}>
        <RevenueBonus month="2026-12" store="s" />
      </QueryClientProvider>,
    );
    expect(await screen.findByText(/Thưởng sinh nhật tháng này/)).toHaveTextContent(/100\.000/);
    expect(screen.getByText("An (ngày 14)")).toBeInTheDocument();
    expect(screen.queryByText(/Bình/)).toBeNull();
  });
});
