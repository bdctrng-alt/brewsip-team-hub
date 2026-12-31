import { fireEvent, render, screen } from "@testing-library/react";
import { beforeEach, expect, it, vi } from "vitest";
import { ReportForm } from "@/components/ReportForm";
import { localDate, reportGroups, type Rule } from "@/lib/performance";

const mutate = vi.fn();
const ship = vi.fn();
vi.mock("@tanstack/react-start", async (load) => ({
  ...(await load<object>()),
  useServerFn: (f: unknown) => f,
}));
vi.mock("@tanstack/react-router", async (load) => ({
  ...(await load<object>()),
  Link: ({ children }: { children: React.ReactNode }) => <a href="/lich-lam">{children}</a>,
}));
vi.mock("@/lib/performance.functions", () => ({ createViolation: vi.fn() }));
vi.mock("@/lib/customer-mistake.functions", () => ({ saveMistake: vi.fn() }));
vi.mock("@/lib/ship-fee.functions", () => ({ saveShipFee: vi.fn() }));
let access: unknown = null;
vi.mock("@/components/AuthProvider", () => ({ useAuth: () => ({ access }) }));
vi.mock("@/components/useSave", () => ({
  useSave: () => ({ run: ship, pending: false, error: "" }),
}));
vi.mock("@/components/PerformanceUI", () => ({
  usePerformanceWrite: () => ({ mutate, isPending: false, error: null }),
}));

const rule = (id: string, name: string, category: string, more: Partial<Rule> = {}) =>
  ({
    id,
    violation_name: name,
    category,
    point_deduction: 2,
    active: true,
    store_id: "s1",
    customer_fault: null,
    ...more,
  }) as Rule;
const rules = [
  rule("late", "Đi muộn 11–15 phút", "Chuyên cần"),
  rule("own", "Lỗi tự thêm", ""),
  rule("dirty", "Khu vực làm việc không sạch", "Vệ sinh"),
  rule("apron", "Không đeo tạp dề", "Đồng phục"),
  rule("off", "Đã tắt", "Đồng phục", { active: false }),
  rule("cup", "Lỗi với khách", "Với khách", { customer_fault: "manager" }),
  rule("self", "Tự báo", "Với khách", { customer_fault: "self" }),
  rule("tick", "Tick xong nhưng chưa làm", "Checklist", { checklist_fault: "ticked" }),
  rule("other", "Cửa hàng khác", "Đồng phục", { store_id: "s2" }),
  rule("all", "Mọi cửa hàng", "Đồng phục", { store_id: null }),
];
beforeEach(() => {
  mutate.mockClear();
  ship.mockClear();
  access = null;
});

it("groups the faults and leaves out what does not belong here", () => {
  const { groups, attendance } = reportGroups(rules, "s1");
  expect(groups.map((g) => [g.name, g.items.map((r) => r.id)])).toEqual([
    ["Với khách", ["cup"]],
    ["Đồng phục", ["apron", "all"]],
    ["Vệ sinh", ["dirty"]],
    ["Khác", ["own"]],
  ]);
  expect(attendance.map((r) => r.id)).toEqual(["late"]);
});

it("person, one tap on the fault, save: today and the fault's name are filled in", () => {
  render(
    <ReportForm
      store="s1"
      rules={rules}
      employees={[
        { id: "e1", store_id: "s1", full_name: "Lan" },
        { id: "e2", store_id: "s1", full_name: "Quản lý" },
      ]}
      reportable={["e1"]}
      onSaved={vi.fn()}
    />,
  );
  expect(screen.queryByRole("option", { name: "Quản lý" })).toBeNull();
  fireEvent.change(screen.getByLabelText("Ai vi phạm?"), { target: { value: "e1" } });
  fireEvent.click(screen.getByRole("radio", { name: /Không đeo tạp dề/ }));
  fireEvent.click(screen.getByRole("button", { name: "Lưu biên bản" }));
  expect(mutate).toHaveBeenCalledWith({
    store_id: "s1",
    employee_id: "e1",
    violation_rule_id: "apron",
    incident_date: localDate(),
    description: "Không đeo tạp dề",
  });
});

it("a mistake with a customer also asks what and in which shift", () => {
  render(
    <ReportForm
      store="s1"
      rules={rules}
      employees={[{ id: "e1", store_id: "s1", full_name: "Lan" }]}
      onSaved={vi.fn()}
    />,
  );
  fireEvent.change(screen.getByLabelText("Ai vi phạm?"), { target: { value: "e1" } });
  expect(screen.queryByText("Ca nào?")).toBeNull();
  fireEvent.click(screen.getByRole("radio", { name: /Lỗi với khách/ }));
  fireEvent.click(screen.getByRole("radio", { name: /Thiếu topping/ }));
  fireEvent.click(screen.getByRole("radio", { name: /chiều/i }));
  fireEvent.click(screen.getByRole("button", { name: "Lưu biên bản" }));
  expect(mutate).toHaveBeenCalledWith({
    store: "s1",
    employee: "e1",
    date: localDate(),
    slot: "afternoon",
    kind: "missing",
    found_by: "manager",
    note: "",
  });
});

it("owned up and shipped to the customer: only the cost, and only for Quản lý and up", () => {
  const form = () => (
    <ReportForm
      store="s1"
      rules={rules}
      employees={[{ id: "e1", store_id: "s1", full_name: "Lan" }]}
      onSaved={vi.fn()}
    />
  );
  const { unmount } = render(form());
  expect(screen.queryByRole("radio", { name: /ship bù/ })).toBeNull();
  unmount();
  access = { owner: true, active: true, memberships: [], stores: [{ id: "s1" }] };
  render(form());
  fireEvent.change(screen.getByLabelText("Ai vi phạm?"), { target: { value: "e1" } });
  fireEvent.click(screen.getByRole("radio", { name: /ship bù/ }));
  fireEvent.change(screen.getByLabelText("Tiền ship hết bao nhiêu?"), {
    target: { value: "32000" },
  });
  expect(screen.getByText(/thưởng tháng giảm/).textContent).toMatch(/20\.000.*quán chịu 12\.000/);
  fireEvent.click(screen.getByRole("button", { name: "Lưu tiền ship" }));
  expect(ship).toHaveBeenCalledWith({
    store: "s1",
    employee: "e1",
    date: localDate(),
    fee: 32000,
    note: "",
  });
  expect(mutate).not.toHaveBeenCalled();
});
