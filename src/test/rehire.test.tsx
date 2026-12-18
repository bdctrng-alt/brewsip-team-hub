import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
const fn = vi.hoisted(() => ({ load: vi.fn(), save: vi.fn() }));
vi.mock("@tanstack/react-start", () => ({ useServerFn: (f: unknown) => f }));
vi.mock("@/lib/rehire.functions", () => ({ getStatusEvents: fn.load, rehireEmployee: fn.save }));
vi.mock("@/components/AuthProvider", () => ({ useAuth: () => ({ access: { userId: "a" } }) }));
import { RehireSection } from "@/components/RehireSection";
import { eventText, rehireInput } from "@/lib/rehire";

describe("Cho quay lại làm", () => {
  it("describes resign / return in plain words", () => {
    expect(
      eventText({
        id: "1",
        action: "rehired",
        date: "2026-12-21",
        reason: "Quay lại part-time",
        login_locked: false,
        by: "Trung",
        at: "",
      }),
    ).toBe("Quay lại làm từ 21/12/2026 · Lý do: Quay lại part-time · Đã mở khóa tài khoản");
    expect(
      eventText({
        id: "2",
        action: "resigned",
        date: "2026-12-18",
        reason: null,
        login_locked: true,
        by: null,
        at: "",
      }),
    ).toBe("Nghỉ việc từ 18/12/2026 · Đã khóa tài khoản đăng nhập");
  });
  it("needs a reason", () => {
    expect(
      rehireInput.safeParse({
        employee_id: "3f1f1c2e-6f55-4a57-9a3e-0c1c1d2e3f40",
        return_date: "2026-12-21",
        reason: "  ",
      }).success,
    ).toBe(false);
  });
  it("only shows the button to people allowed to rehire", async () => {
    fn.load.mockResolvedValue({ can_rehire: false, events: [] });
    const { container } = render(
      <QueryClientProvider client={new QueryClient()}>
        <RehireSection employeeId="e" status="resigned" onRehired={vi.fn()} />
      </QueryClientProvider>,
    );
    await waitFor(() => expect(fn.load).toHaveBeenCalled());
    expect(container).toBeEmptyDOMElement();
  });
  it("sends date and reason, then reports back", async () => {
    fn.load.mockResolvedValue({ can_rehire: true, events: [] });
    fn.save.mockResolvedValue({ ok: true });
    const onRehired = vi.fn();
    render(
      <QueryClientProvider client={new QueryClient()}>
        <RehireSection employeeId="e" status="resigned" onRehired={onRehired} />
      </QueryClientProvider>,
    );
    fireEvent.click(await screen.findByRole("button", { name: "Cho quay lại làm" }));
    fireEvent.change(screen.getByLabelText("Lý do"), { target: { value: "Quay lại" } });
    fireEvent.click(screen.getByRole("button", { name: "Xác nhận quay lại làm" }));
    await waitFor(() => expect(onRehired).toHaveBeenCalled());
    expect(fn.save.mock.calls[0]?.[0].data.reason).toBe("Quay lại");
  });
});
