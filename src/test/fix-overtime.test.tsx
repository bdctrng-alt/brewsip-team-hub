import { beforeEach, describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

const call = vi.hoisted(() => vi.fn());
vi.mock("@tanstack/react-start", async (o) => ({
  ...(await o<Record<string, unknown>>()),
  useServerFn: (f: { fn: string }) => (a: { data: unknown }) => call(f.fn, a?.data),
}));
vi.mock("@/lib/attendance.functions", () =>
  Object.fromEntries(
    [
      "approveHours",
      "approveHoursMany",
      "approveOvertime",
      "createKiosk",
      "fixAttendance",
      "getAttendanceDay",
      "getAttendanceRange",
      "listKiosks",
      "markEarly",
      "markLate",
      "markShiftLeave",
      "revokeKiosk",
      "unbindKiosk",
      "voidPunch",
    ].map((n) => [n, { fn: n }]),
  ),
);
import { AttendanceTab } from "@/components/AttendanceAdmin";
import { fixInput, otOnFix, outsideOf, type AttendanceRecord } from "@/lib/attendance";

const evening = { start: "17:00", end: "22:00" };
const rec = (over: Partial<AttendanceRecord> = {}) =>
  ({
    id: "r1",
    date: "2026-12-25",
    assignment_id: "a1",
    check_in: "2026-12-25T17:00:00+07:00",
    check_out: null,
    paid_minutes: 0,
    ot_minutes: 0,
    ot_reason: null,
    forgot_out: true,
    end: "22:00",
    corrections: [],
    ...over,
  }) as unknown as AttendanceRecord;

describe("minutes outside the shift while typing", () => {
  it("counts early arrival and late leaving", () => {
    expect(outsideOf(evening, "17:00", "22:25")).toBe(25);
    expect(outsideOf(evening, "16:50", "22:25")).toBe(35);
    expect(outsideOf(evening, "17:30", "21:00")).toBe(0);
    expect(outsideOf(evening, "17:00", "")).toBe(0);
    expect(outsideOf(null, "17:00", "23:00")).toBe(0);
  });
  it("asks only above 10 minutes, and keeps or lowers an earlier decision", () => {
    const done = rec({
      check_out: "2026-12-25T22:25:00+07:00",
      paid_minutes: 300,
      ot_minutes: 15,
      ot_reason: "ok",
    });
    expect(otOnFix(rec(), 25)).toEqual({ ask: true, ot: null });
    expect(otOnFix(rec(), 10)).toEqual({ ask: false, ot: null });
    expect(otOnFix(done, 25)).toEqual({ ask: false, ot: null });
    expect(otOnFix(done, 40)).toEqual({ ask: true, ot: null });
    expect(otOnFix(done, 5)).toEqual({ ask: false, ot: 5 });
  });
  it("an older page that sends no overtime still saves", () => {
    const id = "11111111-1111-4111-8111-111111111111";
    const v = fixInput.parse({
      record: id,
      assignment: null,
      store: id,
      employee: null,
      date: null,
      check_in: "2026-12-25T17:00:00+07:00",
      check_out: null,
      reason: "x",
    });
    expect(v.ot).toBeNull();
  });
});

describe("Sửa: one save for the hours and the overtime", () => {
  const open = async () => {
    const day = {
      date: "2026-12-25",
      shifts: [
        {
          assignment_id: "a1",
          name: "Quang",
          shift_name: "Ca Tối 5",
          start: "17:00",
          end: "22:00",
          started: true,
          ended: true,
          leave_reason: null,
          record: rec(),
        },
      ],
      unscheduled: [],
      employees: [],
    };
    call.mockImplementation((fn: string) =>
      Promise.resolve(
        fn === "getAttendanceDay" ? day : fn === "getAttendanceRange" ? [] : { ot_error: "" },
      ),
    );
    render(
      <QueryClientProvider client={new QueryClient()}>
        <AttendanceTab store="s1" />
      </QueryClientProvider>,
    );
    fireEvent.click(await screen.findByRole("button", { name: "Sửa" }));
    fireEvent.change(screen.getByLabelText(/Giờ ra/), { target: { value: "22:25" } });
    fireEvent.change(screen.getByLabelText(/Lý do sửa/), { target: { value: "quên bấm" } });
  };
  const sent = () => call.mock.calls.find((c) => c[0] === "fixAttendance")?.[1];
  beforeEach(() => void call.mockReset());

  it("approves by default", async () => {
    await open();
    fireEvent.click(screen.getByRole("button", { name: "Lưu và duyệt tăng ca" }));
    await waitFor(() => expect(sent()).toMatchObject({ ot: 25, record: "r1" }));
  });
  it("unticked = decided as not paid, so it is not asked again", async () => {
    await open();
    fireEvent.click(screen.getByRole("checkbox"));
    fireEvent.click(screen.getByRole("button", { name: "Lưu" }));
    await waitFor(() => expect(sent()).toMatchObject({ ot: 0 }));
  });
});
