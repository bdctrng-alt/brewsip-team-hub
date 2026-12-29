import { expect, it, vi } from "vitest";
import { render, screen, within } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

const line = { staff: 7, hours: 230.2, pay: 4801753, no_pay: 3, checklists: 0, checklists_done: 0 };
const none = {
  target: 300_000_000,
  shifts_typed: 0,
  shifts_reached: 0,
  shift_bonus: 0,
  revenue_bonus: 0,
};
vi.mock("@tanstack/react-start", () => ({
  useServerFn: () => () =>
    Promise.resolve({
      up_to: "2026-12-29",
      stores: [
        {
          ...line,
          store_id: "cl",
          store_name: "Cát Linh",
          late: 5,
          violations: 4,
          points: 50,
          money: { ...none, revenue: null },
        },
        {
          ...line,
          store_id: "tp",
          store_name: "Thái Phiên",
          no_pay: 0,
          late: 1,
          violations: 1,
          points: 8,
          checklists: 10,
          checklists_done: 5,
          money: {
            revenue: 185_000_000,
            target: 200_000_000,
            shifts_typed: 12,
            shifts_reached: 4,
            shift_bonus: 350_000,
            revenue_bonus: 2_000_000,
          },
        },
      ],
    }),
}));
vi.mock("@/lib/overview.functions", () => ({ getStoreOverview: "overview" }));
vi.mock("@/components/AuthProvider", () => ({
  useAuth: () => ({ access: { userId: "u", owner: true } }),
}));
import { moneyOf, moneyTotal, withoutPay, type OverviewLine } from "@/lib/overview";
import { StoreComparison } from "@/components/StoreComparison";

it("one line per subject with the stores and the total next to each other", async () => {
  render(
    <QueryClientProvider client={new QueryClient()}>
      <StoreComparison />
    </QueryClientProvider>,
  );
  const cells = async (name: string) =>
    within((await screen.findByRole("rowheader", { name })).closest("tr")!)
      .getAllByRole("cell")
      .map((c) => c.textContent);
  expect(await cells("Đi muộn")).toEqual(["5", "1", "6"]);
  expect(await cells("Vi phạm đã duyệt")).toEqual(["4−50 điểm", "1−8 điểm", "5−58 điểm"]);
  expect(await cells("Checklist đã xong")).toEqual(["Chưa có", "50%5/10", "50%5/10"]);
  expect(await cells("Lương tạm tính")).toEqual(["4,8 tr", "4,8 tr", "9,6 tr"]);
  expect(await cells("Doanh thu")).toEqual(["Chưa nhập", "185 tr92% mục tiêu", "185 trchưa đủ"]);
  expect(await cells("Ca đạt mục tiêu")).toEqual(["Chưa nhập", "4/12", "4/12"]);
  expect(await cells("Thưởng ca")).toEqual(["0", "350.000", "350.000"]);
  expect(await cells("Thưởng doanh thu tháng")).toEqual(["0", "2 tr", "2 tr"]);
  expect(screen.queryByText("Chưa nhập lương")).toBeNull();
  // Only the store with more late arrivals is marked; the total never is.
  const late = screen.getByRole("rowheader", { name: "Đi muộn" }).closest("tr")!;
  expect([...late.querySelectorAll(".bg-amber-100")].map((e) => e.textContent)).toEqual(["5"]);
});

it("without a salary: working staff only, no Partner or Operating Partner", () => {
  const e = (id: string, position: string, user_id: string | null = null) => ({
    id,
    full_name: id,
    store_id: "cl",
    user_id,
    position,
  });
  const staff = [
    e("none", "Barista"),
    e("zero", "Barista"),
    e("paid", "Barista"),
    e("op-no-account", "Operating Partner"),
    e("partner-account", "Barista", "u1"),
    e("partner-elsewhere", "Barista", "u2"),
  ];
  const pay = [
    { employee_id: "zero", base_salary: 0, hourly_rate: null },
    { employee_id: "paid", base_salary: null, hourly_rate: 25000 },
  ];
  const roles = [
    { user_id: "u1", store_id: "cl", role: "partner" },
    { user_id: "u2", store_id: "tp", role: "partner" },
  ];
  expect(withoutPay(staff, pay, roles).map((x) => x.id)).toEqual([
    "none",
    "zero",
    "partner-elsewhere",
  ]);
});

it("revenue and bonus: approved shifts only, and the saved sheet once it is sent", () => {
  const row = (revenue: number | null, status: "approved" | "pending" | null) => ({
    date: "2027-01-05",
    slot: "morning" as const,
    shift: "Ca sáng",
    revenue,
    status,
    target: 100,
  });
  const rows = [row(150, "approved"), row(80, "approved"), row(500, "pending"), row(null, null)];
  const paid = { revenue_actual: null, shift_paid: 70, revenue_paid: 0 };
  const live = { ...paid, revenue_target: 1000 } as never;
  expect(moneyOf({ sheet: null, live }, rows)).toMatchObject({
    revenue: 230,
    shifts_typed: 2,
    shifts_reached: 1,
    shift_bonus: 70,
  });
  const sheet = { revenue_actual: 900, shift_paid: 60, revenue_paid: 40 } as never;
  expect(moneyOf({ sheet, live: null }, [])).toMatchObject({
    revenue: 900,
    target: null,
    shift_bonus: 60,
    revenue_bonus: 40,
  });
  // One store could not be read: no total that looks complete.
  expect(moneyTotal([{ money: null } as OverviewLine])).toBeNull();
});
