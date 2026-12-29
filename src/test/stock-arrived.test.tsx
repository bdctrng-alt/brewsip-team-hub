import { fireEvent, render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { beforeEach, expect, it, vi } from "vitest";

const getDay = vi.hoisted(() => vi.fn());
vi.mock("@tanstack/react-start", async (original) => ({
  ...(await original<object>()),
  useServerFn: () => getDay,
}));
vi.mock("@/components/AuthProvider", () => ({ useAuth: () => ({ access: { userId: "a" } }) }));
import { StockQuick } from "@/components/StockQuick";
import type { Move, StockDay } from "@/lib/stock";

const move = (id: string, item: string, by_bill: boolean) =>
  ({
    id,
    item,
    by_bill,
    item_id: id,
    action: "in",
    at: "2026-12-29T03:00:00Z",
    entered_at: null,
    by: "Lâm",
    qty: 12,
    sub: 0,
    unit: "hộp",
    sub_unit: null,
    reason: null,
    note: "",
    ordered: null,
    expires_at: null,
    finished: false,
    can_undo: false,
  }) as Move;
const day = (over: Partial<StockDay>) =>
  ({
    date: "2026-12-29",
    today: "2026-12-29",
    can_manage: true,
    can_take_bills: true,
    must_punch: false,
    items: [],
    moves: [move("1", "Sữa tươi", true)],
    late: [],
    expiring: [],
    bills: [],
    ...over,
  }) as unknown as StockDay;
const show = (d: StockDay) =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <StockQuick store="s" d={d} part="in" />
    </QueryClientProvider>,
  );
beforeEach(() => getDay.mockReset());

it("Quản lý sees what came in today, also from a bill, and on the day before", async () => {
  getDay.mockResolvedValue(day({ date: "2026-12-28", moves: [move("2", "Cốc giấy", false)] }));
  show(day({}));
  screen.getByText(/Sữa tươi: 12 hộp/);
  fireEvent.click(screen.getByRole("button", { name: "Ngày trước" }));
  await screen.findByText(/Cốc giấy: 12 hộp/);
  expect(screen.queryByText(/Sữa tươi/)).toBeNull();
  expect(getDay).toHaveBeenCalledWith({ data: { store: "s", date: "2026-12-28" } });
});
it("staff see today only: the database gives them no other day", () => {
  show(day({ can_manage: false, can_take_bills: false }));
  screen.getByText(/Sữa tươi: 12 hộp/);
  expect(screen.queryByRole("button", { name: "Ngày trước" })).toBeNull();
});
