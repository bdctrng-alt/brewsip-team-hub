import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { beforeEach, expect, it, vi } from "vitest";

const call = vi.hoisted(() => vi.fn());
vi.mock("@tanstack/react-start", () => ({
  useServerFn: (f: unknown) => (a: unknown) => call(f, a),
}));
vi.mock("@/lib/stock.functions", () => ({
  getCupDays: "days",
  handleCups: "handle",
  getMissedCounts: "missed",
}));
vi.mock("@/components/AuthProvider", () => ({ useAuth: () => ({ access: { userId: "u" } }) }));
vi.mock("@/components/StockQuick", () => ({ STOCK: "v1-stock" }));
import { CupDays, CupHandling } from "@/components/StockCups";

const day = (date: string, handled: object | null = null) => ({
  date,
  evening_by: "Khải",
  morning_by: "Lan",
  lines: [
    { item: "Cốc M", sub_unit: "cái", diff: -7 },
    { item: "Cốc L", sub_unit: "cái", diff: 2 },
  ],
  handled,
});
const done = { note: "Đã nhắc Khải", by: "Tâm", at: "2026-12-29T03:00:00Z" };
const show = (ui: React.ReactElement) =>
  render(<QueryClientProvider client={new QueryClient()}>{ui}</QueryClientProvider>);
beforeEach(() => call.mockReset());

it("lists each day, how much it was off and what the manager did", async () => {
  call.mockResolvedValue([day("2026-12-30"), day("2026-12-29", done)]);
  const onDate = vi.fn();
  show(<CupDays store="s" onDate={onDate} />);
  expect(await screen.findByText("2 ngày")).toBeInTheDocument();
  expect(screen.getAllByText("Cốc M thiếu 7 cái; Cốc L dư 2 cái")).toHaveLength(2);
  expect(screen.getByText("Chưa ghi xử lý")).toBeInTheDocument();
  expect(screen.getByText("Đã xử lý: Đã nhắc Khải (Tâm)")).toBeInTheDocument();
  fireEvent.click(screen.getByRole("button", { name: /29\/12/ }));
  expect(onDate).toHaveBeenCalledWith("2026-12-29");
});
it("the manager writes what was done", async () => {
  let handled: object | null = null;
  call.mockImplementation((f: string) => {
    if (f === "handle") handled = done;
    return Promise.resolve(f === "days" ? [day("2026-12-29", handled)] : { ok: true });
  });
  show(<CupHandling store="s" date="2026-12-29" />);
  fireEvent.click(await screen.findByRole("button", { name: "Đếm nhầm" }));
  fireEvent.click(screen.getByRole("button", { name: "Lưu cách xử lý" }));
  expect(await screen.findByText("Đã xử lý:")).toBeInTheDocument();
  expect(call).toHaveBeenCalledWith("handle", {
    data: { store: "s", date: "2026-12-29", note: "Đếm nhầm" },
  });
});
it("asks nothing on a day that matched", async () => {
  call.mockResolvedValue([day("2026-12-29")]);
  const { container } = show(<CupHandling store="s" date="2026-12-28" />);
  await waitFor(() => expect(call).toHaveBeenCalled());
  expect(container.textContent).toBe("");
});
