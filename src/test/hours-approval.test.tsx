import { beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import type { ReactNode } from "react";

type Call = [string, { rows?: { employee_id: string; hours: number }[] } & Record<string, unknown>];
const h = vi.hoisted(() => ({
  calls: [] as unknown[],
  reply: (_n: string, _d: unknown): unknown => ({}),
  fns: (names: string[]) => Object.fromEntries(names.map((n) => [n, { fn: n }])),
}));
vi.mock("@tanstack/react-start", async (o) => ({
  ...(await o<Record<string, unknown>>()),
  useServerFn: (f: { fn: string }) => (arg: { data: unknown }) => {
    h.calls.push([f.fn, arg?.data]);
    return Promise.resolve(h.reply(f.fn, arg?.data));
  },
}));
vi.mock("@/components/StoreContext", () => ({
  useStore: () => ({ store: "s1" }),
  PickStoreNotice: () => null,
}));
vi.mock("@/components/AuthProvider", () => ({ useAuth: () => ({ access: { userId: "u" } }) }));
vi.mock("@/lib/bonus-sheet.functions", () =>
  h.fns([
    "decideBonusSheet",
    "getBonusMonth",
    "getBonusSettings",
    "reopenBonusSheet",
    "saveBonusSettings",
    "saveBonusSheet",
    "saveTimesheet",
    "setProbation",
  ]),
);
vi.mock("@/lib/attendance.functions", () =>
  h.fns([
    "approveHours",
    "approveHoursMany",
    "approveOvertime",
    "createKiosk",
    "fixAttendance",
    "getAttendanceDay",
    "getAttendanceMonth",
    "getAttendanceRange",
    "listKiosks",
    "markEarly",
    "markLate",
    "markShiftLeave",
    "revokeKiosk",
    "unbindKiosk",
    "voidPunch",
  ]),
);
import { BonusSheetView } from "@/components/BonusSheet";
import { AttendanceTab } from "@/components/AttendanceAdmin";
import { hoursPayload, hoursRow, withQr } from "@/lib/hours-form";
import { makeUpOf, pendingOf, type AttendanceRecord } from "@/lib/attendance";
import type { BonusPerson } from "@/lib/bonus-sheet";

const calls = () => h.calls as Call[];
const wrap = (x: ReactNode) =>
  render(<QueryClientProvider client={new QueryClient()}>{x}</QueryClientProvider>);
const person = (id: string, over: Partial<BonusPerson> = {}) =>
  ({
    employee_id: id,
    full_name: id,
    kind: "part_time",
    hours: 0,
    ot_hours: 0,
    late_count: 0,
    late_minutes: 0,
    absences: 0,
    abandoned: 0,
    leave_days: 0,
    has_hours: false,
    tasks_assigned: 0,
    tasks_done: 0,
    checklist_score: null,
    violation_count: 0,
    violation_points: 0,
    kpi_score: 100,
    coef: 0,
    attendance_ok: false,
    performance_bonus: 0,
    revenue_bonus: 0,
    shift_bonus: 0,
    attendance_bonus: 0,
    birthday_bonus: 0,
    total: 0,
    ...over,
  }) as unknown as BonusPerson;
const qr = (id: string, hours: number, over = {}) => ({
  employee_id: id,
  full_name: id,
  hours,
  ot_hours: 0,
  late_count: 0,
  late_minutes: 0,
  unexcused_absences: 0,
  approved_leave_days: 0,
  forgot_out: 0,
  pending: 0,
  self: false,
  records: 1,
  shifts: 1,
  ...over,
});
beforeEach(() => {
  cleanup();
  h.calls.length = 0;
});

describe("Nhập giờ làm", () => {
  it("never sends an empty box as 0 hours", async () => {
    h.reply = (n) => {
      if (n === "getBonusMonth")
        return [
          {
            store_id: "s1",
            store_name: "TP",
            view: "full",
            can_approve: true,
            is_owner: true,
            sheet: null,
            live: {
              people: [person("A"), person("B"), person("C"), person("Me")],
              settings: { performance_fund: 1, revenue_fund: 1, attendance_fund: 1 },
              revenue_reached: false,
              revenue_actual: null,
            },
          },
        ];
      if (n === "getAttendanceMonth")
        return [
          qr("A", 52.5),
          qr("B", 40, { pending: 2 }),
          qr("C", 0, { records: 0, shifts: 0 }),
          qr("Me", 30, { self: true }),
        ];
      return {};
    };
    wrap(<BonusSheetView month="2026-12" store="s1" filters={{ employee: "", kind: "" }} />);
    fireEvent.click(await screen.findByText("Nhập giờ làm"));
    await waitFor(() =>
      expect((screen.getByLabelText("Giờ làm A") as HTMLInputElement).value).toBe("52.5"),
    );
    expect(screen.getByText(/B \(2\)/)).toBeTruthy();
    fireEvent.change(screen.getByLabelText("Bỏ ca A"), { target: { value: "1" } });
    fireEvent.click(screen.getByText("Lưu giờ làm"));
    await waitFor(() => expect(calls().some((c) => c[0] === "saveTimesheet")).toBe(true));
    const sent = calls().find((c) => c[0] === "saveTimesheet")![1].rows!;
    expect(sent.map((r) => [r.employee_id, r.hours])).toEqual([["A", 52.5]]);
  });
  it("asks for hours when only another box is filled, and refuses text", () => {
    const r = hoursRow(person("A"));
    expect(hoursPayload([r]).rows).toEqual([]);
    expect(hoursPayload([{ ...r, late_count: "2" }]).errors).toHaveLength(1);
    expect(hoursPayload([{ ...r, hours: "8h" }]).errors).toHaveLength(1);
    expect(hoursPayload([{ ...r, hours: "0" }])).toMatchObject({
      errors: [],
      rows: [{ hours: 0 }],
    });
    expect(hoursPayload([{ ...r, hours: "7,5" }]).rows[0]).toMatchObject({ hours: 7.5 });
  });
  it("keeps saved numbers until asked to replace them", () => {
    const saved = [hoursRow(person("A", { has_hours: true, hours: 10 }))];
    expect(withQr(saved, [qr("A", 52)], false)[0]).toMatchObject({ hours: "10", qr: 52 });
    expect(withQr(saved, [qr("A", 52)], true)[0]).toMatchObject({ hours: "52" });
  });
});

const rec = (over: Partial<AttendanceRecord>): AttendanceRecord => ({
  id: "r1",
  employee_id: "e",
  date: "2026-12-20",
  assignment_id: null,
  shift_name: null,
  start: null,
  end: null,
  check_in: "2026-12-19T23:51:00Z",
  check_out: "2026-12-20T14:58:00Z",
  in_source: "qr",
  out_source: "qr",
  late_minutes: 0,
  late: false,
  paid_minutes: 0,
  forgot_out: false,
  pay_status: "pending",
  corrections: [],
  name: "An",
  ...over,
});
describe("Duyệt giờ", () => {
  const show = (
    unscheduled: AttendanceRecord[],
    shifts: unknown[] = [],
    onSchedule?: () => void,
    voided: unknown[] = [],
  ) => {
    h.reply = (n, d) =>
      n === "getAttendanceDay"
        ? { date: (d as { date: string }).date, shifts, unscheduled, voided, employees: [] }
        : n === "getAttendanceRange"
          ? []
          : {};
    wrap(<AttendanceTab store="s1" onSchedule={onSchedule} />);
  };
  it("lists an off-schedule punch until a manager approves minutes", async () => {
    const day = { date: "2026-12-20", shifts: [], employees: [] };
    expect(pendingOf({ ...day, unscheduled: [rec({})] })[0]?.what).toContain("chờ duyệt giờ");
    expect(pendingOf({ ...day, unscheduled: [rec({ pay_status: "approved" })] })).toEqual([]);
    show([rec({})]);
    fireEvent.change(await screen.findByLabelText("Số giờ duyệt An"), { target: { value: "16" } });
    expect((screen.getByText("Duyệt giờ") as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(screen.getByLabelText("Số giờ duyệt An"), { target: { value: "8" } });
    fireEvent.click(screen.getByText("Duyệt giờ"));
    await waitFor(() =>
      expect(calls().find((c) => c[0] === "approveHours")?.[1]).toMatchObject({ minutes: 487 }),
    );
  });
  it("tells the manager which paid meals still need a shift on the schedule", async () => {
    const day = { date: "2026-12-20", shifts: [], employees: [] };
    const paid = rec({ pay_status: "approved", paid_minutes: 906, meals: 2 });
    expect(makeUpOf({ ...day, unscheduled: [paid] })).toHaveLength(1);
    expect(makeUpOf({ ...day, unscheduled: [rec({}), { ...paid, meals: 0 }] })).toEqual([]);
    const onSchedule = vi.fn();
    show([paid], [], onSchedule);
    expect(await screen.findByText(/Đã cộng 2 bữa ăn/)).toBeTruthy();
    fireEvent.click(screen.getByText("Xếp lịch bù"));
    expect(onSchedule).toHaveBeenCalledTimes(1);
  });
  it("takes a mistaken punch away in one tap, also without Ra ca, and can bring it back", async () => {
    const gone = {
      id: "r2",
      name: "Bình",
      check_in: "2026-12-20T16:10:00Z",
      check_out: null,
      by_name: "QL",
      at: "2026-12-20T17:00:00Z",
      self: false,
    };
    show([rec({ check_out: null, pay_status: null })], [], undefined, [gone]);
    fireEvent.click(await screen.findByText("Hủy, chấm nhầm"));
    await waitFor(() =>
      expect(calls().find((c) => c[0] === "voidPunch")?.[1]).toEqual({ record: "r1", void: true }),
    );
    expect(screen.getByText("Đã hủy (1)")).toBeTruthy();
    fireEvent.click(screen.getByText("Khôi phục"));
    await waitFor(() =>
      expect(calls().filter((c) => c[0] === "voidPunch")[1]?.[1]).toEqual({
        record: "r2",
        void: false,
      }),
    );
  });
  it("offers no button on one's own hours", async () => {
    show([rec({ self: true })]);
    expect(await screen.findByText(/Đây là giờ của bạn/)).toBeTruthy();
    expect(screen.queryByText("Duyệt giờ")).toBeNull();
    expect(screen.queryByText("Hủy, chấm nhầm")).toBeNull();
  });
  it("confirms a forgotten Ra ca at the shift end", async () => {
    const r = rec({
      assignment_id: "a",
      start: "07:00",
      end: "15:00",
      check_out: null,
      forgot_out: true,
    });
    show(
      [],
      [
        {
          assignment_id: "a",
          employee_id: "e",
          name: "An",
          shift_name: "Full sáng",
          start: "07:00",
          end: "15:00",
          started: true,
          ended: true,
          record: r,
        },
      ],
    );
    fireEvent.click(await screen.findByText("Xác nhận làm đến hết ca (15:00)"));
    await waitFor(() =>
      expect(calls().find((c) => c[0] === "fixAttendance")?.[1]).toMatchObject({
        record: "r1",
        check_out: "2026-12-20T15:00:00+07:00",
      }),
    );
  });
  const late = (over: Partial<AttendanceRecord> = {}) => {
    const r = rec({
      assignment_id: "a",
      start: "12:00",
      end: "17:00",
      check_in: "2026-12-20T05:04:00Z",
      check_out: "2026-12-20T10:24:00Z",
      paid_minutes: 296,
      ot_note: "quên ra ca",
      ...over,
    });
    return {
      assignment_id: "a",
      employee_id: "e",
      name: "An",
      shift_name: "Ca Chiều",
      start: "12:00",
      end: "17:00",
      started: true,
      ended: true,
      record: r,
    };
  };
  it("refuses overtime in one tap", async () => {
    show([], [late()]);
    fireEvent.click(await screen.findByText("Không duyệt"));
    await waitFor(() =>
      expect(calls().find((c) => c[0] === "approveOvertime")?.[1]).toEqual({
        record: "r1",
        minutes: 0,
        reason: "",
      }),
    );
  });
  it("shows a refused overtime and lets the manager change it", async () => {
    show([], [late({ ot_minutes: 0, ot_reason: "Quản lý không tính tăng ca" })]);
    expect(await screen.findByText(/không duyệt tăng ca/)).toBeTruthy();
    expect(screen.queryByText("Không duyệt")).toBeNull();
    fireEvent.click(screen.getByText("Đổi duyệt tăng ca"));
    expect(screen.getByText("Không duyệt")).toBeTruthy();
  });
  it("offers no overtime decision on one's own shift", async () => {
    show([], [late({ self: true })]);
    expect(await screen.findByText(/quên ra ca/)).toBeTruthy();
    expect(screen.queryByText("Duyệt tăng ca")).toBeNull();
    expect(screen.queryByText("Không duyệt")).toBeNull();
  });
});
