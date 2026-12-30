import { beforeEach, describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

const call = vi.hoisted(() => vi.fn());
vi.mock("@tanstack/react-start", () => ({
  useServerFn: (f: unknown) => (a: unknown) => call(f, a),
}));
vi.mock("@tanstack/react-router", () => ({ Link: () => null, useNavigate: () => vi.fn() }));
vi.mock("@/lib/inbox.functions", () => ({ getInbox: "inbox" }));
vi.mock("@/lib/stock.functions", () => ({ seenNoCount: "seen" }));
vi.mock("@/lib/payroll.functions", () => ({ getPayrollMonth: "pay", getAdvanceList: "advance" }));
vi.mock("@/lib/bonus-sheet.functions", () => ({ getBonusMonth: "bonus" }));
vi.mock("@/lib/revenue.functions", () => ({ getRevenueMonth: "revenue" }));
vi.mock("@/lib/mykpi.functions", () => ({ getMyKpi: "kpi" }));
vi.mock("@/lib/attendance.functions", () => ({ getAttendanceRange: "range" }));
vi.mock("@/components/AuthProvider", () => ({
  useAuth: () => ({
    access: { userId: "u", owner: false, active: true, stores: [], storeRoles: [] },
  }),
}));
vi.mock("@/components/StoreContext", () => ({
  useStore: () => ({ store: "s", setStore: vi.fn() }),
}));
import { InboxButton } from "@/components/ApprovalInbox";
import { MyKpiCard } from "@/components/MyKpiCard";
import { AttendanceMonth } from "@/components/AttendanceMonth";
import { ConfirmButton } from "@/components/ConfirmButton";
import { auditField, auditValue } from "@/lib/activity-labels";
import { contractOf } from "@/lib/contract.server";
import { scheduleInput } from "@/lib/schedule";
import { confirmLeave, setUnsaved } from "@/lib/unsaved";
import { tokenSubject } from "@/lib/access";

const show = (ui: React.ReactElement) =>
  render(<QueryClientProvider client={new QueryClient()}>{ui}</QueryClientProvider>);
beforeEach(() => {
  call.mockReset();
});

describe("L16: a failed load is not shown as 'nothing to do'", () => {
  it("approval inbox", async () => {
    call.mockRejectedValue(new Error("Không tải được danh sách việc cần duyệt."));
    show(<InboxButton />);
    fireEvent.click(screen.getByRole("button", { name: "Việc cần bạn duyệt" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("Không tải được danh sách");
    call.mockResolvedValue([{ kind: "raise", store_id: "s", store_name: "TP", count: 2 }]);
    fireEvent.click(screen.getByRole("button", { name: "Thử lại" }));
    expect(await screen.findByText("Việc cần bạn duyệt (2)")).toBeInTheDocument();
    expect(screen.getByLabelText("Việc cần bạn duyệt: 2")).toBeInTheDocument();
  });
  it("own KPI", async () => {
    call.mockImplementation(() => Promise.reject(new Error("Không tải được điểm KPI của bạn.")));
    show(<MyKpiCard />);
    expect(await screen.findByRole("alert")).toHaveTextContent("điểm KPI");
  });
});

it("a month without checklist is 'Chưa đủ dữ liệu', not 100 points", async () => {
  call.mockResolvedValue([
    {
      store_id: "s",
      store_name: "TP",
      month: "2026-12",
      kpi_score: 100,
      checklist_score: null,
      tasks_done: 0,
      tasks_assigned: 0,
      violation_points: 0,
      violations: [],
      coef: 1,
      coef_bands: [],
      late_count: 0,
      eligible: true,
      ineligible_reason: null,
    },
  ]);
  show(<MyKpiCard />);
  expect(await screen.findByText("Chưa đủ dữ liệu")).toBeInTheDocument();
  expect(screen.queryByText("/ 100 điểm")).toBeNull();
});

it("staff see checklist and violations only, no word about points a manager adds", async () => {
  call.mockResolvedValue([
    {
      store_id: "s",
      store_name: "TP",
      month: "2026-12",
      kpi_score: 92,
      checklist_score: 97,
      tasks_done: 30,
      tasks_assigned: 31,
      violation_points: 5,
      violations: [{ date: "2026-12-02", name: "Đi muộn", points: 5 }],
      coef: 1,
      coef_bands: [{ min: 95, coef: 1 }],
      late_count: 1,
      eligible: true,
      ineligible_reason: null,
    },
  ]);
  show(<MyKpiCard />);
  expect(await screen.findByText("92")).toBeInTheDocument();
  const text = document.body.textContent ?? "";
  expect(text).toContain("Điểm này = điểm checklist − điểm vi phạm");
  expect(text).not.toMatch(/chủ động|quản lý|hệ số|Điểm KPI/i);
});

it("P2: the month table asks for the whole month once", async () => {
  call.mockResolvedValue([]);
  show(<AttendanceMonth store="s" today="2026-12-23" onPick={() => {}} />);
  await screen.findByText("Tháng này chưa có lịch hay chấm công.");
  expect(call).toHaveBeenCalledTimes(1);
  expect(call).toHaveBeenCalledWith("range", {
    data: { store: "s", from: "2026-12-01", to: "2026-12-31" },
  });
});

it("a confirm button acts only after the second press", () => {
  const go = vi.fn();
  show(
    <ConfirmButton label="Không phép (trừ điểm)" title="Trừ điểm?" onConfirm={go}>
      x
    </ConfirmButton>,
  );
  fireEvent.click(screen.getByRole("button", { name: "Không phép (trừ điểm)" }));
  expect(go).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button", { name: "Không phép (trừ điểm)" }));
  expect(go).toHaveBeenCalledTimes(1);
});

describe("L12: schedule", () => {
  it("always says which version it started from", () => {
    const base = { store: "3f1f1c2e-6f55-4a57-9a3e-0c1c1d2e3f40", week: "2026-12-21", items: [] };
    expect(scheduleInput.safeParse(base).success).toBe(false);
    expect(scheduleInput.safeParse({ ...base, expected: null }).success).toBe(true);
  });
  it("asks before losing unsaved ticks, and only then", () => {
    const ask = vi.spyOn(window, "confirm").mockReturnValue(false);
    expect(confirmLeave()).toBe(true);
    expect(ask).not.toHaveBeenCalled();
    setUnsaved(true);
    expect(confirmLeave()).toBe(false);
    setUnsaved(false);
    ask.mockRestore();
  });
});

describe("P1: version checks", () => {
  const ctx = (rpc: ReturnType<typeof vi.fn>, target: string) =>
    ({ supabase: { rpc }, target }) as never;
  it("remembers a good answer, never a failure", async () => {
    const bad = vi.fn().mockResolvedValue({ data: null, error: { message: "x" } });
    await contractOf(ctx(bad, "t1"), "c");
    await contractOf(ctx(bad, "t1"), "c");
    expect(bad).toHaveBeenCalledTimes(2);
    const good = vi.fn().mockResolvedValue({ data: 1, error: null });
    await contractOf(ctx(good, "t1"), "c");
    expect((await contractOf(ctx(good, "t1"), "c")).data).toBe(1);
    expect(good).toHaveBeenCalledTimes(1);
    // The other database is asked on its own.
    await contractOf(ctx(good, "t2"), "c");
    expect(good).toHaveBeenCalledTimes(2);
  });
  it("reads the person from a token, or nothing", () => {
    const id = "3f1f1c2e-6f55-4a57-9a3e-0c1c1d2e3f40";
    expect(tokenSubject(`a.${btoa(JSON.stringify({ sub: id }))}.c`)).toBe(id);
    expect(tokenSubject(`a.${btoa(JSON.stringify({ sub: "x,y" }))}.c`)).toBeNull();
    expect(tokenSubject("junk")).toBeNull();
  });
});

it("L19: change log values in plain words", () => {
  expect(auditField("hourly_rate")).toBe("Lương theo giờ");
  expect(auditValue("resigned")).toBe("Đã nghỉ việc");
  expect(auditValue("2026-12-23")).toBe("23/12/2026");
  expect(auditValue(null)).toBe("(trống)");
});
