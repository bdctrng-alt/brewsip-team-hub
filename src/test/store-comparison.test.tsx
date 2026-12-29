import { expect, it, vi } from "vitest";
import { render, screen, within } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

const line = { staff: 7, hours: 230.2, pay: 4801753, no_pay: 3, checklists: 0, checklists_done: 0 };
vi.mock("@tanstack/react-start", () => ({
  useServerFn: () => () =>
    Promise.resolve({
      up_to: "2026-12-29",
      stores: [
        { ...line, store_id: "cl", store_name: "Cát Linh", late: 5, violations: 4, points: 50 },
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
        },
      ],
    }),
}));
vi.mock("@/lib/overview.functions", () => ({ getStoreOverview: "overview" }));
vi.mock("@/components/AuthProvider", () => ({
  useAuth: () => ({ access: { userId: "u", owner: true } }),
}));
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
  expect(await cells("Lương tạm tính (đ)")).toEqual(["4.801.753", "4.801.753", "9.603.506"]);
  // Only the store with more late arrivals is marked; the total never is.
  const late = screen.getByRole("rowheader", { name: "Đi muộn" }).closest("tr")!;
  expect([...late.querySelectorAll(".bg-amber-100")].map((e) => e.textContent)).toEqual(["5"]);
});
