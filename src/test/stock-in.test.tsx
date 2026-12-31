import { fireEvent, render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { expect, it, vi } from "vitest";

const call = vi.hoisted(() => vi.fn());
vi.mock("@tanstack/react-start", () => ({ useServerFn: () => call }));
vi.mock("@/lib/stock.functions", () => ({ getStockIn: "in" }));
vi.mock("@/components/AuthProvider", () => ({ useAuth: () => ({ access: { userId: "u" } }) }));
vi.mock("@/components/StockQuick", () => ({ STOCK: "v1-stock" }));
import { StockIn } from "@/components/StockIn";

it("adds up a week or a month and opens the day of a delivery", async () => {
  call.mockResolvedValue({
    items: [
      {
        item_id: "1",
        item: "Sữa tươi",
        unit: "hộp",
        sub_unit: null,
        qty: 36,
        sub: 0,
        moves: [
          { id: "a", date: "2026-12-30", by: "Lâm", qty: 24, sub: 0, supplier: "Mộc" },
          { id: "b", date: "2026-12-28", by: "Lan", qty: 12, sub: 0, supplier: "" },
        ],
      },
    ],
    waiting: 1,
  });
  const onDate = vi.fn();
  const client = new QueryClient();
  const ui = (kind: "week" | "month") => (
    <QueryClientProvider client={client}>
      <StockIn store="s" kind={kind} date="2026-12-31" today="2026-12-31" onDate={onDate} />
    </QueryClientProvider>
  );
  const { rerender } = render(ui("week"));
  expect(await screen.findByText("36 hộp")).toBeInTheDocument();
  expect(screen.getByText(/Còn 1 bill chưa nhập số/)).toBeInTheDocument();
  const asked = () => call.mock.lastCall![0].data;
  expect(asked()).toEqual({ store: "s", from: "2026-12-28", to: "2027-01-03" });
  expect(screen.getByRole("button", { name: "Tuần sau" })).toBeDisabled();
  fireEvent.click(screen.getByRole("button", { name: /30\/12/ }));
  expect(onDate).toHaveBeenCalledWith("2026-12-30");
  rerender(ui("month"));
  await vi.waitFor(() => expect(asked()).toMatchObject({ from: "2026-12-01", to: "2026-12-31" }));
  fireEvent.click(screen.getByRole("button", { name: "Tháng trước" }));
  await vi.waitFor(() => expect(asked()).toMatchObject({ from: "2026-11-01", to: "2026-11-30" }));
});
