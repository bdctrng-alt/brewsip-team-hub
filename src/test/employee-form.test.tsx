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
const existing = {
  id: "3f1f1c2e-6f55-4a57-9a3e-0c1c1d2e3f40",
  employee_code: "NV0007",
  full_name: "Old employee",
  phone: "0900000007",
  position: "Barista",
  employment_type: "part_time" as const,
  store_id: "67b75b42-99e8-40f2-91f2-22dca56a7e19",
  start_date: "",
  date_of_birth: "",
  status: "active" as const,
};
function open(employee: typeof existing | null = null) {
  const onSaved = vi.fn();
  render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { mutations: { retry: false } } })}
    >
      <EmployeeForm
        employee={employee}
        storeId="67b75b42-99e8-40f2-91f2-22dca56a7e19"
        onClose={vi.fn()}
        onSaved={onSaved}
      />
    </QueryClientProvider>,
  );
  if (!employee) {
    fireEvent.change(screen.getByLabelText(/Họ tên/), { target: { value: "Test employee" } });
    fireEvent.change(screen.getByLabelText(/Số điện thoại/), { target: { value: "0912 345 678" } });
    fireEvent.change(screen.getByLabelText(/^Vị trí/), { target: { value: "Barista" } });
    fireEvent.change(screen.getByLabelText(/Ngày sinh/), { target: { value: "2001-02-03" } });
  }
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
    expect(input.employee_code).toBe("");
    expect(input.status).toBe("active");
    expect(input.position).toBe("Barista");
    expect(input.date_of_birth).toBe("2001-02-03");
    expect(onSaved).toHaveBeenCalledWith(
      expect.objectContaining({ full_name: "Test employee", created: true }),
    );
  });
  it("generates the staff code and starts as active, so neither is asked on create", () => {
    open();
    expect(screen.queryByLabelText(/Mã nhân viên/)).toBeNull();
    expect(screen.queryByLabelText("Trạng thái")).toBeNull();
    expect(screen.queryByText(/tự động/)).toBeNull();
  });
  it("shows the staff code read-only when editing", () => {
    open(existing);
    expect(screen.getByLabelText("Mã nhân viên")).toHaveValue("NV0007");
    expect(screen.getByLabelText("Mã nhân viên")).toBeDisabled();
  });
  it("requires a phone number", async () => {
    open();
    fireEvent.change(screen.getByLabelText(/Số điện thoại/), { target: { value: "12" } });
    fireEvent.submit(screen.getByRole("button", { name: "Lưu hồ sơ" }).closest("form")!);
    await screen.findByText(/số điện thoại hợp lệ/);
    expect(save).not.toHaveBeenCalled();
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
    const onSaved = open(existing);
    fireEvent.change(screen.getByLabelText("Trạng thái"), { target: { value: "resigned" } });
    // Asks once more first: saving locks the person's login.
    fireEvent.click(screen.getByRole("button", { name: "Lưu hồ sơ" }));
    expect(save).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: "Lưu hồ sơ" }));
    await waitFor(() => expect(onSaved).toHaveBeenCalledOnce());
    expect(save.mock.calls[0]?.[0].data.status).toBe("resigned");
  });
});

describe("Phone and position of someone not at work", () => {
  const bare = { ...existing, phone: "", position: "" };
  it.each(["inactive", "resigned"])(
    "saves %s without a phone number or position",
    async (status) => {
      save.mockResolvedValue({ id: "saved" });
      const onSaved = open(bare);
      fireEvent.change(screen.getByLabelText("Trạng thái"), { target: { value: status } });
      expect(screen.getByLabelText(/Số điện thoại/)).not.toBeRequired();
      expect(screen.getByLabelText(/^Vị trí/)).not.toBeRequired();
      fireEvent.click(screen.getByRole("button", { name: "Lưu hồ sơ" }));
      if (status === "resigned") fireEvent.click(screen.getByRole("button", { name: "Lưu hồ sơ" }));
      await waitFor(() => expect(onSaved).toHaveBeenCalledOnce());
      expect(save.mock.calls[0]?.[0].data).toMatchObject({ status, phone: "", position: "" });
    },
  );
  it("still asks for the phone number while the person is working", async () => {
    open(bare);
    fireEvent.submit(screen.getByRole("button", { name: "Lưu hồ sơ" }).closest("form")!);
    await screen.findByText(/số điện thoại hợp lệ/);
    expect(save).not.toHaveBeenCalled();
  });
});

describe("Employee date boxes", () => {
  it("an empty birthday stays empty (no date of today is saved)", async () => {
    save.mockResolvedValue({ id: "saved" });
    const onSaved = open(existing);
    expect(screen.getByLabelText(/Ngày sinh/)).toHaveValue("");
    expect(screen.getAllByText("Chưa nhập").length).toBeGreaterThan(0);
    fireEvent.click(screen.getByRole("button", { name: "Lưu hồ sơ" }));
    await waitFor(() => expect(onSaved).toHaveBeenCalledOnce());
    expect(save.mock.calls[0]?.[0].data.date_of_birth).toBe("");
    expect(save.mock.calls[0]?.[0].data.start_date).toBe("");
  });
});

describe("Partner positions", () => {
  it("offers Partner and Operating Partner and hides the contract type for them", () => {
    open();
    expect(screen.getByLabelText("Loại hợp đồng")).toBeInTheDocument();
    fireEvent.change(screen.getByLabelText(/^Vị trí/), { target: { value: "Partner" } });
    expect(screen.queryByLabelText("Loại hợp đồng")).toBeNull();
    fireEvent.change(screen.getByLabelText(/^Vị trí/), { target: { value: "Operating Partner" } });
    expect(screen.queryByLabelText("Loại hợp đồng")).toBeNull();
    fireEvent.change(screen.getByLabelText(/^Vị trí/), { target: { value: "Barista" } });
    expect(screen.getByLabelText("Loại hợp đồng")).toBeInTheDocument();
  });
});

describe("Date typos", () => {
  it("explains a birth year typed as 0008 instead of saving", async () => {
    open();
    fireEvent.change(screen.getByLabelText(/Ngày sinh/), { target: { value: "0008-06-28" } });
    fireEvent.click(screen.getByRole("button", { name: "Lưu hồ sơ" }));
    await screen.findByText(/năm sinh phải từ 1940 đến 2015/);
    expect(save).not.toHaveBeenCalled();
  });
});
