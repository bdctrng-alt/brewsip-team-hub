import { fireEvent, render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { beforeEach, expect, it, vi } from "vitest";

const call = vi.hoisted(() => vi.fn());
vi.mock("@tanstack/react-start", () => ({ useServerFn: () => call }));
vi.mock("@/lib/stock.functions", () => ({ getMissedCounts: "missed" }));
vi.mock("@/components/AuthProvider", () => ({ useAuth: () => ({ access: { userId: "u" } }) }));
vi.mock("@/components/StockQuick", () => ({ STOCK: "v1-stock" }));
import { MissedCounts } from "@/components/StockMissed";

const onDate = vi.fn();
const show = () =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <MissedCounts store="s" onDate={onDate} />
    </QueryClientProvider>,
  );
beforeEach(() => {
  window.scrollTo = vi.fn();
});

it("lists the evenings, who left last, and opens the day", async () => {
  call.mockResolvedValue([
    { date: "2026-12-29", by: "Khải", at: "2026-12-29T16:00:50Z", skipped: true },
    { date: "2026-12-28", by: "Khải", at: "2026-12-28T16:06:36Z", skipped: true },
    { date: "2026-12-27", by: "Lan", at: null, skipped: false },
  ]);
  show();
  expect(await screen.findByText("3 tối")).toBeInTheDocument();
  expect(screen.getByText("Người ra ca cuối: Khải 2 tối, Lan 1 tối.")).toBeInTheDocument();
  expect(screen.getAllByText("App đã nhắc nhưng vẫn ra ca")).toHaveLength(2);
  fireEvent.click(screen.getByRole("button", { name: /29\/12/ }));
  expect(onDate).toHaveBeenCalledWith("2026-12-29");
});
it("shows nothing on a database without SQL 107", async () => {
  call.mockResolvedValue(null);
  const { container } = show();
  await vi.waitFor(() => expect(call).toHaveBeenCalled());
  expect(container.textContent).toBe("");
});
