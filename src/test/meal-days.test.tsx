import { fireEvent, render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { expect, it, vi } from "vitest";

const getMealDays = vi.hoisted(() => vi.fn());
vi.mock("@tanstack/react-start", async (load) => ({
  ...(await load<object>()),
  useServerFn: (f: unknown) => f,
}));
vi.mock("@/lib/payroll.functions", () => ({ getMealDays }));
vi.mock("@/components/AuthProvider", () => ({ useAuth: () => ({ access: { userId: "a" } }) }));
import { MealDays } from "@/components/MealDays";

const line = { employee_id: "e", full_name: "Lan", meal_count: 3, meal_pay: 75000 };
const show = (count: number) =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <MealDays l={{ ...line, meal_count: count }} store="s" month="2026-12" />
    </QueryClientProvider>,
  );

it("opens the days, and says so when the hours changed after saving", async () => {
  getMealDays.mockResolvedValue([
    { date: "2026-12-20", from: "2026-12-20T00:00:00Z", to: "2026-12-20T15:00:00Z", meals: 2 },
  ]);
  show(3);
  expect(getMealDays).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button", { name: "Xem 3 bữa ăn của Lan" }));
  await screen.findByText("Chủ Nhật 20/12");
  screen.getByText("Làm liền 07:00 đến 22:00");
  screen.getByText(/bây giờ là 2 bữa/);
});
it("nothing to open without a meal", () => {
  show(0);
  expect(screen.queryByRole("button")).toBeNull();
});
