import { beforeEach, describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
const save = vi.hoisted(() => vi.fn());
vi.mock("@tanstack/react-start", () => ({ useServerFn: () => save }));
vi.mock("@/lib/v1.functions", () => ({ saveEmployee: {} }));
vi.mock("@/components/AuthProvider", () => ({
  useAuth: () => ({
    access: {
      userId: "a",
      active: true,
      owner: true,
      storeRoles: [],
      stores: [
        { id: "67b75b42-99e8-40f2-91f2-22dca56a7e19", store_name: "Test store", is_active: true },
      ],
    },
  }),
}));
import { EmployeeForm } from "@/components/EmployeeForm";
beforeEach(() => {
  save.mockReset();
});
function open() {
  const onSaved = vi.fn();
  render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { mutations: { retry: false } } })}
    >
      <EmployeeForm
        employee={null}
        storeId="67b75b42-99e8-40f2-91f2-22dca56a7e19"
        onClose={vi.fn()}
        onSaved={onSaved}
      />
    </QueryClientProvider>,
  );
  fireEvent.change(screen.getByLabelText("Mã nhân viên"), { target: { value: "NV001" } });
  fireEvent.change(screen.getByLabelText("Họ tên"), { target: { value: "Test employee" } });
  return onSaved;
}
describe("Employee create form", () => {
  it("sends a profile without account or salary and reports success only after save", async () => {
    save.mockResolvedValue({ id: "saved" });
    const onSaved = open();
    fireEvent.click(screen.getByRole("button", { name: "Lưu hồ sơ" }));
    await waitFor(() => expect(onSaved).toHaveBeenCalledOnce());
    const input = save.mock.calls[0]?.[0].data;
    expect(input.full_name).toBe("Test employee");
    expect(input.store_id).toBe("67b75b42-99e8-40f2-91f2-22dca56a7e19");
    expect(input).not.toHaveProperty("user_id");
    expect(input).not.toHaveProperty("base_salary");
  });
  it("does not report success when server rejects the write", async () => {
    save.mockRejectedValue(new Error("Mã nhân viên đã tồn tại."));
    const onSaved = open();
    fireEvent.click(screen.getByRole("button", { name: "Lưu hồ sơ" }));
    await screen.findByText("Mã nhân viên đã tồn tại.");
    expect(screen.getByRole("alert")).toHaveTextContent("Mã nhân viên đã tồn tại.");
    expect(onSaved).not.toHaveBeenCalled();
  });
  it("resigned is saved as a status, not an employee deletion", async () => {
    save.mockResolvedValue({ id: "saved" });
    const onSaved = open();
    fireEvent.change(screen.getByLabelText("Trạng thái"), { target: { value: "resigned" } });
    fireEvent.click(screen.getByRole("button", { name: "Lưu hồ sơ" }));
    await waitFor(() => expect(onSaved).toHaveBeenCalledOnce());
    expect(save.mock.calls[0]?.[0].data.status).toBe("resigned");
  });
});
