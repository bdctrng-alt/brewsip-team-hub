import { fireEvent, render, screen } from "@testing-library/react";
import { useState, type ReactNode } from "react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { beforeEach, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({
  getStockDay: vi.fn(),
  getStockReport: vi.fn(),
  getStockIn: vi.fn(),
}));
vi.mock("@tanstack/react-start", async (original) => ({
  ...(await original<object>()),
  useServerFn: (f: unknown) => f,
}));
vi.mock("@/lib/stock.functions", async (original) => ({ ...(await original<object>()), ...h }));
vi.mock("@/components/AuthProvider", () => ({ useAuth: () => ({ access: { userId: "a" } }) }));
import { StockToday } from "@/components/StockAdmin";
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
const report = { lines: [], missing: [], need: [], outs: [], changes: [], count_id: null };
const show = (ui: ReactNode) =>
  render(<QueryClientProvider client={new QueryClient()}>{ui}</QueryClientProvider>);
const days: Record<string, StockDay> = {
  "2026-12-29": day({}),
  "2026-12-28": day({ date: "2026-12-28", moves: [move("2", "Cốc giấy", false)] }),
};
beforeEach(() => {
  h.getStockDay.mockImplementation(async ({ data }) => days[data.date ?? "2026-12-29"]);
  h.getStockReport.mockResolvedValue(report);
  h.getStockIn.mockResolvedValue({ items: [], waiting: 0 });
});
function Days() {
  const [date, setDate] = useState<string>();
  const [part, setPart] = useState<string>();
  return (
    <StockToday
      store="s"
      date={date}
      part={part}
      onPart={setPart}
      onDate={(d, p) => {
        setDate(d);
        setPart(p);
      }}
    />
  );
}

it("Quản lý sees what came in, also from a bill; the opened part stays open on the day before", async () => {
  show(<Days />);
  fireEvent.click(await screen.findByRole("button", { name: /Hàng đã nhập/ }));
  await screen.findByLabelText("Sửa Sữa tươi");
  fireEvent.click(screen.getByRole("button", { name: "Ngày trước" }));
  await screen.findByLabelText("Sửa Cốc giấy");
  expect(screen.queryByText("Sữa tươi")).toBeNull();
  fireEvent.click(screen.getByRole("button", { name: "Quay lại Xem kho" }));
  await screen.findByRole("button", { name: /Hàng đã nhập/ });
});
it("day, week and month of what came in are one place", async () => {
  show(<Days />);
  fireEvent.click(await screen.findByRole("button", { name: /Hàng đã nhập/ }));
  await screen.findByLabelText("Sửa Sữa tươi");
  fireEvent.click(screen.getByRole("button", { name: "Tuần" }));
  await screen.findByText("Tuần này chưa ghi nhập hàng.");
  fireEvent.click(screen.getByRole("button", { name: "Tháng" }));
  await screen.findByText("Tháng này chưa ghi nhập hàng.");
  fireEvent.click(screen.getByRole("button", { name: "Ngày" }));
  await screen.findByLabelText("Sửa Sữa tươi");
});
it("the shift sees today only; the way to earlier days is for Quản lý", () => {
  const onDays = vi.fn();
  const staff = day({ can_manage: false, can_take_bills: false });
  const { unmount } = show(<StockQuick store="s" d={staff} part="in" />);
  screen.getByText(/Sữa tươi: 12 hộp/);
  expect(screen.queryByRole("button", { name: /các ngày trước/ })).toBeNull();
  unmount();
  show(<StockQuick store="s" d={day({})} part="in" onDays={onDays} />);
  fireEvent.click(screen.getByRole("button", { name: /các ngày trước/ }));
  expect(onDays).toHaveBeenCalled();
});
