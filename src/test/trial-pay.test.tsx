import { beforeEach, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

const call = vi.hoisted(() => vi.fn());
vi.mock("@tanstack/react-start", () => ({ useServerFn: () => call }));
vi.mock("@/lib/raise.functions", () => ({ saveTrial: "trial" }));
import { TrialSection } from "@/components/TrialPay";
import { trialRate, trialSaveInput, trialText, type Trial } from "@/lib/trial";

const id = "3f1f1c2e-6f55-4a57-9a3e-0c1c1d2e3f40";
const trial: Trial = {
  sessions: 10,
  mode: "percent",
  amount: 80,
  from_date: null,
  ended_on: null,
  done: 3,
  last_day: null,
  active: true,
};
const show = (t: Trial | null, canEdit = true, hourly: number | null = 25000) =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <TrialSection employeeId={id} trial={t} hourly={hourly} canEdit={canEdit} />
    </QueryClientProvider>,
  );
beforeEach(() => {
  call.mockReset();
  call.mockResolvedValue({ ok: true });
});

it("fixed amount, or a percent of the hourly pay", () => {
  expect(trialRate({ mode: "fixed", amount: 18000 }, 25000)).toBe(18000);
  expect(trialRate({ mode: "percent", amount: 80 }, 25000)).toBe(20000);
  expect(trialRate({ mode: "percent", amount: 80 }, null)).toBeNull();
  expect(trialText(trial, 25000)).toBe("80% lương giờ (20.000 đ/giờ)");
});

it("refuses more than 100% and 0 buổi", () => {
  const ok = { sessions: 10, mode: "percent", amount: 80 };
  const parse = (t: object) =>
    trialSaveInput.safeParse({ action: "set", employee_id: id, trial: t, from_date: "" }).success;
  expect(parse(ok)).toBe(true);
  expect(parse({ ...ok, amount: 101 })).toBe(false);
  expect(parse({ ...ok, sessions: 0 })).toBe(false);
});

it("starts at 10 buổi and 18.000 đ, and can switch to 80%", async () => {
  show(null);
  fireEvent.click(screen.getByRole("button", { name: "Đặt lương thử việc" }));
  expect(screen.getByLabelText("Số buổi thử việc")).toHaveValue("10");
  expect(screen.getByLabelText("Lương thử việc mỗi giờ (đ)")).toHaveValue("18.000");
  fireEvent.click(screen.getByRole("radio", { name: "Phần trăm lương giờ" }));
  expect(screen.getByText(/10 buổi đầu tính 20\.000 đ\/giờ/)).toBeInTheDocument();
  fireEvent.click(screen.getByRole("button", { name: "Lưu lương thử việc" }));
  await waitFor(() =>
    expect(call).toHaveBeenCalledWith({
      data: {
        action: "set",
        employee_id: id,
        trial: { sessions: 10, mode: "percent", amount: 80 },
        from_date: "",
      },
    }),
  );
});

it("staff see their own progress without buttons; no hourly pay = nothing to set", () => {
  const { unmount } = show(trial, false);
  expect(screen.getByText(/đã làm 3\/10 buổi/)).toBeInTheDocument();
  expect(screen.queryByRole("button")).toBeNull();
  unmount();
  show(null, true, null);
  expect(screen.queryByRole("button")).toBeNull();
});
