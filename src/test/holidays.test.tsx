import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { beforeEach, expect, it, vi } from "vitest";

const f = vi.hoisted(() => ({
  getHolidays: vi.fn(),
  saveHoliday: vi.fn(),
  removeHoliday: vi.fn(),
}));
vi.mock("@tanstack/react-start", async (load) => ({
  ...(await load<object>()),
  useServerFn: (x: unknown) => x,
}));
vi.mock("@/lib/payroll.functions", () => f);
const stores = [
  { id: "s1", store_name: "Thái Phiên", is_active: true },
  { id: "s2", store_name: "Cát Linh", is_active: true },
  { id: "s3", store_name: "Đã đóng", is_active: false },
];
vi.mock("@/components/AuthProvider", () => ({
  useAuth: () => ({ access: { userId: "a", stores } }),
}));
vi.mock("@/components/StoreContext", () => ({ useStore: () => ({ store: "s2" }) }));
import { Holidays } from "@/components/Holidays";
import { holidaySaveInput, parseMultiplier } from "@/lib/payroll";

const show = () =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <Holidays />
    </QueryClientProvider>,
  );
beforeEach(() => vi.clearAllMocks());

it("reads the multiplier with a comma, a dot or an x", () => {
  expect(["3", "1,5", "1.5", "x3", " × 2 "].map(parseMultiplier)).toEqual([3, 1.5, 1.5, 3, 2]);
  for (const s of ["", "ba", "1,555", "-3", "1.000.000"]) expect(parseMultiplier(s)).toBeNaN();
  const id = "4c8313f6-a516-43ea-8a40-00cfbe08b92f";
  const ok = (multiplier: number) =>
    holidaySaveInput.safeParse({ stores: [id], day: "2027-01-01", multiplier }).success;
  expect([ok(1.5), ok(10), ok(1), ok(11), ok(NaN)]).toEqual([true, true, false, false, false]);
});
it("saves the day and multiplier for the ticked stores", async () => {
  f.getHolidays.mockResolvedValue([]);
  f.saveHoliday.mockResolvedValue({ ok: true });
  show();
  const save = await screen.findByRole("button", { name: "Lưu ngày lễ" });
  fireEvent.change(screen.getByLabelText("Ngày"), { target: { value: "2027-01-01" } });
  fireEvent.change(screen.getByLabelText("Lương giờ nhân mấy"), { target: { value: "1" } });
  expect(save).toHaveProperty("disabled", true);
  expect(screen.queryByLabelText("Đã đóng")).toBeNull();
  fireEvent.change(screen.getByLabelText("Lương giờ nhân mấy"), { target: { value: "1,5" } });
  screen.getByText(/37\.500/);
  fireEvent.click(screen.getByLabelText("Thái Phiên"));
  fireEvent.click(save);
  await waitFor(() => expect(f.saveHoliday).toHaveBeenCalled());
  expect(f.saveHoliday.mock.calls[0]?.[0]).toEqual({
    data: { stores: ["s2", "s1"], day: "2027-01-01", multiplier: 1.5 },
  });
});
it("shows the saved days; Bỏ asks first", async () => {
  f.getHolidays.mockResolvedValue([
    { id: "h", store_id: "s2", store_name: "Cát Linh", day: "2027-01-01", multiplier: 1.5 },
  ]);
  show();
  await screen.findByText("nhân 1,5");
  fireEvent.click(screen.getByRole("button", { name: "Bỏ" }));
  expect(f.removeHoliday).not.toHaveBeenCalled();
  screen.getByText(/tính lương như ngày thường/);
});
it("nothing for people who are not Owner", async () => {
  f.getHolidays.mockResolvedValue(null);
  const { container } = show();
  await waitFor(() => expect(f.getHolidays).toHaveBeenCalled());
  expect(container.innerHTML).toBe("");
});
