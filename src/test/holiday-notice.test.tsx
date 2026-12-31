import { cleanup, render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { holidayLines, type HolidayDay } from "@/lib/payroll";

const f = vi.hoisted(() => ({ load: vi.fn(), stores: [{ id: "tp" }] }));
vi.mock("@tanstack/react-start", () => ({ useServerFn: (x: unknown) => x }));
vi.mock("@/lib/payroll.functions", () => ({ getHolidayDays: f.load }));
vi.mock("@/lib/performance", () => ({ localDate: () => "2026-12-31" }));
vi.mock("@/components/AuthProvider", () => ({
  useAuth: () => ({ access: { userId: "u", stores: f.stores } }),
}));
import { HolidayNotice } from "@/components/HolidayNotice";

const h = (store_id: string, day: string, multiplier: number): HolidayDay => ({
  store_id,
  store_name: store_id === "tp" ? "Thái Phiên" : "Cát Linh",
  day,
  multiplier,
});
const show = (p: { from?: string; to?: string; store?: string } = {}) =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <HolidayNotice {...p} />
    </QueryClientProvider>,
  );
beforeEach(() => {
  f.load.mockReset();
  f.stores = [{ id: "tp" }];
});
afterEach(cleanup);

it("home: the next 14 days, without the store name for one store", async () => {
  f.load.mockResolvedValue([h("tp", "2027-01-01", 3)]);
  show();
  expect((await screen.findByLabelText("Lương ngày lễ")).textContent).toBe(
    "Ngày 1/1: lương giờ x3",
  );
  expect(f.load).toHaveBeenCalledWith({ data: { from: "2026-12-31", to: "2027-01-14" } });
});
it("home: names the store when the person has two", async () => {
  f.stores = [{ id: "tp" }, { id: "cl" }];
  f.load.mockResolvedValue([h("tp", "2027-01-01", 3)]);
  show();
  await screen.findByText("Ngày 1/1: lương giờ x3 ở Thái Phiên");
});
it("schedule: only the store shown", async () => {
  f.load.mockResolvedValue([h("cl", "2027-01-01", 3), h("tp", "2027-01-02", 1.5)]);
  show({ from: "2026-12-28", to: "2027-01-03", store: "tp" });
  expect((await screen.findByLabelText("Lương ngày lễ")).textContent).toBe(
    "Ngày 2/1: lương giờ x1,5",
  );
});
it("same day and multiplier at two stores is one line, today is marked", () => {
  expect(
    holidayLines([h("cl", "2027-01-01", 3), h("tp", "2027-01-01", 3)], "2027-01-01", true),
  ).toEqual(["Ngày 1/1 (hôm nay): lương giờ x3 ở Cát Linh, Thái Phiên"]);
});
it("shows nothing without a holiday or when loading fails", async () => {
  f.load.mockResolvedValueOnce([]).mockRejectedValueOnce(new Error("x"));
  for (const n of [1, 2]) {
    const v = show();
    await vi.waitFor(() => expect(f.load).toHaveBeenCalledTimes(n));
    await new Promise((r) => setTimeout(r, 20));
    expect(v.container.textContent).toBe("");
    v.unmount();
  }
});
