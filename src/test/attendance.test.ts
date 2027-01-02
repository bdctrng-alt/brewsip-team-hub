import { describe, expect, it, vi } from "vitest";
import {
  fixInput,
  hoursText,
  leaveInput,
  monthSummaryInput,
  otInput,
  punchInput,
  qrLink,
  vnIso,
  vnTime,
  codeToSend,
  saveTicket,
  scanInput,
} from "@/lib/attendance";

const id = "54e7b1bc-f6f9-496b-9cab-fd12bb207316";
describe("chấm công QR", () => {
  it("mã QR đúng dạng mới được gửi đi", () => {
    expect(
      punchInput.safeParse({ code: `${id}.59012345.0123456789abcdef`, action: "in" }).success,
    ).toBe(true);
    expect(punchInput.safeParse({ code: "abc", action: "in" }).success).toBe(false);
    expect(punchInput.safeParse({ code: `${id}.1.0123456789abcdef`, action: "x" }).success).toBe(
      false,
    );
  });
  it("vé quét mã (SQL 57) chỉ dùng cho đúng mã đã quét", () => {
    const c = `${id}.59012345.0123456789abcdef`;
    const store = new Map<string, string>();
    vi.stubGlobal("sessionStorage", {
      getItem: (k: string) => store.get(k) ?? null,
      setItem: (k: string, v: string) => void store.set(k, v),
    });
    expect(codeToSend(c)).toBe(c);
    saveTicket(c, undefined);
    saveTicket(c, "x.y.z.w");
    expect(codeToSend(c)).toBe(c);
    saveTicket(c, `${c}.fedcba9876543210`);
    expect(codeToSend(c)).toBe(`${c}.fedcba9876543210`);
    expect(scanInput.safeParse({ code: codeToSend(c) }).success).toBe(true);
    expect(codeToSend(`${id}.59012346.0123456789abcdef`)).toBe(`${id}.59012346.0123456789abcdef`);
    vi.unstubAllGlobals();
  });
  it("QR mở thẳng trang Chấm công", () => {
    expect(qrLink("https://app.example", "a.b.c")).toBe("https://app.example/cham-cong?c=a.b.c");
  });
  it("giờ Hà Nội", () => {
    expect(vnIso("2026-12-21", "07:05")).toBe("2026-12-21T07:05:00+07:00");
    expect(vnTime("2026-12-21T00:05:00Z")).toBe("07:05");
    expect(hoursText(285)).toBe("4 giờ 45 phút");
    expect(hoursText(300)).toBe("5 giờ");
  });
  it("sửa chấm công cần lý do và giờ ra sau giờ vào", () => {
    const base = { record: id, assignment: null, store: id, employee: null, date: null };
    const ok = {
      ...base,
      check_in: "2026-12-21T07:05:00+07:00",
      check_out: "2026-12-21T12:00:00+07:00",
      reason: "quên bấm",
    };
    expect(fixInput.safeParse(ok).success).toBe(true);
    expect(fixInput.safeParse({ ...ok, reason: " " }).success).toBe(false);
    expect(fixInput.safeParse({ ...ok, check_out: "2026-12-21T06:00:00+07:00" }).success).toBe(
      false,
    );
  });
});

describe("SQL 18 inputs", () => {
  const id = "11111111-1111-4111-8111-111111111111";
  it("OT needs a reason and 0–720 minutes", () => {
    expect(otInput.safeParse({ record: id, minutes: 30, reason: "dọn kho" }).success).toBe(true);
    expect(otInput.safeParse({ record: id, minutes: 30, reason: "  " }).success).toBe(true);
    expect(otInput.safeParse({ record: id, minutes: 721, reason: "x" }).success).toBe(false);
    expect(otInput.safeParse({ record: id, minutes: -1, reason: "x" }).success).toBe(false);
  });
  it("leave reason may be cleared with null", () => {
    expect(leaveInput.safeParse({ assignment: id, reason: null }).success).toBe(true);
    expect(leaveInput.safeParse({ assignment: id, reason: "ốm" }).success).toBe(true);
  });
  it("month summary takes YYYY-MM", () => {
    expect(monthSummaryInput.safeParse({ store: id, month: "2026-12" }).success).toBe(true);
    expect(monthSummaryInput.safeParse({ store: id, month: "2026-13" }).success).toBe(false);
  });
});

describe("kiosk device key (SQL 21)", () => {
  it("creates a key once and reuses it", async () => {
    const { kioskDeviceKey, KIOSK_DEVICE_KEY, kioskTokenInput } = await import("@/lib/attendance");
    const store = new Map<string, string>();
    const s = {
      getItem: (k: string) => store.get(k) ?? null,
      setItem: (k: string, v: string) => void store.set(k, v),
    };
    const a = kioskDeviceKey(s, new Uint8Array(43).fill(7));
    expect(a).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(store.get(KIOSK_DEVICE_KEY)).toBe(a);
    expect(kioskDeviceKey(s, new Uint8Array(43).fill(9))).toBe(a);
    expect(
      kioskTokenInput.safeParse({ token: "x".repeat(32), device: a, staging: false }).success,
    ).toBe(true);
    expect(
      kioskTokenInput.safeParse({ token: "x".repeat(32), device: "short", staging: false }).success,
    ).toBe(false);
  });
});

import { monthTable, pendingOf, type AttendanceDay, type AttendanceRecord } from "@/lib/attendance";

const rec = (over: Partial<AttendanceRecord> = {}): AttendanceRecord => ({
  id: "r",
  employee_id: "e",
  date: "2026-12-19",
  assignment_id: "a",
  shift_name: "Ca Sáng",
  start: "07:00",
  end: "12:00",
  check_in: "2026-12-19T00:00:00Z",
  check_out: "2026-12-19T05:00:00Z",
  in_source: "qr",
  out_source: "qr",
  late_minutes: 0,
  late: false,
  paid_minutes: 300,
  forgot_out: false,
  corrections: [],
  ...over,
});
const day = (
  record: AttendanceRecord | null,
  extra: Partial<AttendanceDay> = {},
): AttendanceDay => ({
  date: "2026-12-19",
  shifts: [
    {
      assignment_id: "a",
      employee_id: "e",
      name: "An",
      shift_name: "Ca Sáng",
      start: "07:00",
      end: "12:00",
      started: true,
      ended: true,
      record,
    },
  ],
  unscheduled: [],
  employees: [],
  ...extra,
});

describe("danh sách cần xử lý", () => {
  it("ca bình thường không có gì", () => {
    expect(pendingOf(day(rec()))).toEqual([]);
  });
  it("muộn chưa chọn thì hiện, đã chọn thì hết", () => {
    expect(pendingOf(day(rec({ late: true, late_minutes: 15 })))).toHaveLength(1);
    expect(pendingOf(day(rec({ late: true, late_minutes: 15, late_status: "excused" })))).toEqual(
      [],
    );
  });
  it("làm quá giờ ca hơn 10 phút cần duyệt tăng ca; đã quyết (kể cả 0 phút) thì hết", () => {
    const over = { check_out: "2026-12-19T05:40:00Z" };
    expect(pendingOf(day(rec(over)))[0]?.what).toContain("chưa duyệt tăng ca");
    expect(pendingOf(day(rec({ ...over, ot_minutes: 0, ot_reason: "không tính" })))).toEqual([]);
    expect(pendingOf(day(rec({ check_out: "2026-12-19T05:10:00Z" })))).toEqual([]);
  });
  it("quên Ra ca và vắng chưa ghi nghỉ có phép", () => {
    expect(pendingOf(day(rec({ check_out: null, forgot_out: true })))[0]?.what).toContain(
      "quên Ra ca",
    );
    expect(pendingOf(day(null))[0]?.what).toContain("vắng");
  });
  it("tự ý bỏ ca đã ghi thì hết việc cần xử lý, bảng tháng vẫn tính là vắng", () => {
    const d = day(null);
    const no_show = { marked: false, repeat: false, points: 15 };
    const open = { ...d, shifts: d.shifts.map((s) => ({ ...s, no_show })) };
    const done = {
      ...d,
      shifts: d.shifts.map((s) => ({ ...s, no_show: { ...no_show, marked: true } })),
    };
    expect(pendingOf(open)).toHaveLength(1);
    expect(pendingOf(done)).toEqual([]);
    expect(monthTable([done])[0]?.total).toMatchObject({ absent: 1, noShow: 1, pending: false });
    expect(monthTable([open])[0]?.total).toMatchObject({ absent: 1, noShow: 0, pending: true });
  });
});

import { createRequestInput } from "@/lib/requests";

describe("xin nghỉ / đổi ca", () => {
  const a = "54e7b1bc-f6f9-496b-9cab-fd12bb207316";
  it("xin nghỉ không cần người, nhờ làm hộ cần người, đổi ca cần cả ca của người kia", () => {
    const base = { assignment: a, cover: null, cover_assignment: null, reason: "Ốm" };
    expect(createRequestInput.safeParse({ ...base, kind: "leave" }).success).toBe(true);
    expect(createRequestInput.safeParse({ ...base, kind: "cover" }).success).toBe(false);
    expect(createRequestInput.safeParse({ ...base, kind: "cover", cover: a }).success).toBe(true);
    expect(createRequestInput.safeParse({ ...base, kind: "swap", cover: a }).success).toBe(false);
    expect(
      createRequestInput.safeParse({ ...base, kind: "swap", cover: a, cover_assignment: a })
        .success,
    ).toBe(true);
    expect(createRequestInput.safeParse({ ...base, kind: "leave", reason: " " }).success).toBe(
      false,
    );
  });
});

import { canExplain, explainUntil } from "@/lib/performance";
describe("violation explanation window (SQL 42)", () => {
  const approved = "2026-12-20T05:00:00Z";
  it("pending is always open", () => {
    expect(explainUntil({ status: "pending", approved_at: null })).toBe("open");
    expect(canExplain({ status: "pending", approved_at: null })).toBe(true);
  });
  it("approved: 3 days after approval", () => {
    const at = Date.parse(approved);
    expect(canExplain({ status: "approved", approved_at: approved }, at + 2 * 86400000)).toBe(true);
    expect(canExplain({ status: "approved", approved_at: approved }, at + 3 * 86400000 + 1)).toBe(
      false,
    );
  });
  it("rejected is closed", () => {
    expect(canExplain({ status: "rejected", approved_at: null })).toBe(false);
  });
});
describe("vnDateTime", () => {
  it("shows Việt Nam time", async () => {
    const { vnDateTime } = await import("@/lib/performance");
    expect(vnDateTime("2026-12-23T05:50:00Z")).toBe("12:50 ngày 23/12");
  });
});
describe("approval inbox rows (SQL 44)", () => {
  it("puts the make-up schedule reminder next to Chấm công (SQL 60)", async () => {
    const { INBOX, inboxRows } = await import("@/lib/inbox");
    const row = { store_id: "s", store_name: "TP", count: 1 };
    const rows = inboxRows([
      { ...row, kind: "advance" },
      { ...row, kind: "make_up", note: "Khải 20/12" },
      { ...row, kind: "attendance" },
    ]);
    expect(rows.map((r) => r.kind)).toEqual(["attendance", "make_up", "advance"]);
    expect(INBOX.make_up.href).toBe("/lich-lam?tab=cham-cong");
  });
  it("orders by kind then store and drops unknown kinds", async () => {
    const { inboxRows } = await import("@/lib/inbox");
    const rows = inboxRows([
      { kind: "training", store_id: "a", store_name: "Thái Phiên", count: 1 },
      { kind: "violation", store_id: "b", store_name: "Thái Phiên", count: 2 },
      { kind: "violation", store_id: "c", store_name: "Cát Linh", count: 1 },
      { kind: "something_new" as never, store_id: "a", store_name: "X", count: 3 },
      { kind: "payroll", store_id: "a", store_name: "Thái Phiên", count: 0 },
    ]);
    expect(rows.map((r) => `${r.kind}:${r.store_name}`)).toEqual([
      "violation:Cát Linh",
      "violation:Thái Phiên",
      "training:Thái Phiên",
    ]);
  });
});
describe("Duyệt tăng ca button", () => {
  it("only after Ra ca with >10 min outside the shift", async () => {
    const { canDecideOt } = await import("@/lib/attendance");
    const base = {
      id: "r",
      employee_id: "e",
      date: "2026-12-20",
      assignment_id: "a",
      shift_name: "Ca Chiều",
      start: "12:00",
      end: "17:00",
      in_source: "qr" as const,
      out_source: "qr" as const,
      late_minutes: 0,
      late: false,
      forgot_out: false,
      corrections: [],
    };
    // still working
    expect(
      canDecideOt({ ...base, check_in: "2026-12-20T05:22:00Z", check_out: null, paid_minutes: 0 }),
    ).toBe(false);
    // 07:00–12:12, paid 299 min → 13 min extra
    expect(
      canDecideOt({
        ...base,
        check_in: "2026-12-20T00:00:00Z",
        check_out: "2026-12-20T05:12:00Z",
        paid_minutes: 299,
      }),
    ).toBe(true);
    // 5 min extra only
    expect(
      canDecideOt({
        ...base,
        check_in: "2026-12-20T00:00:00Z",
        check_out: "2026-12-20T05:05:00Z",
        paid_minutes: 300,
      }),
    ).toBe(false);
    // ≤10 min auto-approved by the database (ot_auto): no button
    expect(
      canDecideOt({
        ...base,
        check_in: "2026-12-20T00:00:00Z",
        check_out: "2026-12-20T05:07:00Z",
        paid_minutes: 300,
        ot_minutes: 7,
        ot_auto: true,
      }),
    ).toBe(false);
    // already approved: keep the button to change it
    expect(
      canDecideOt({
        ...base,
        check_in: "2026-12-20T00:00:00Z",
        check_out: "2026-12-20T05:05:00Z",
        paid_minutes: 300,
        ot_minutes: 30,
        ot_reason: "x",
      }),
    ).toBe(true);
  });
});
describe("KPI colours (SQL 46)", () => {
  it("full, reduced and no bonus", async () => {
    const { scoreTone } = await import("@/lib/mykpi");
    expect(scoreTone({ coef: 1 })).toBe("good");
    expect(scoreTone({ coef: 0.85 })).toBe("warn");
    expect(scoreTone({ coef: 0 })).toBe("bad");
  });
});

describe("staff overtime note (SQL 47)", () => {
  const base = {
    id: "r",
    employee_id: "e",
    date: "2026-12-20",
    assignment_id: "a",
    shift_name: "Ca Sáng",
    start: "07:00",
    end: "12:00",
    in_source: "qr" as const,
    out_source: "qr" as const,
    late_minutes: 0,
    late: false,
    forgot_out: false,
    corrections: [],
    check_in: "2026-12-20T00:00:00Z",
    check_out: "2026-12-20T05:12:00Z",
    paid_minutes: 300,
  };
  it("asks for a reason past 10 minutes until the manager decides", async () => {
    const { canWriteOtNote, outsideMinutes } = await import("@/lib/attendance");
    expect(outsideMinutes(base)).toBe(12);
    expect(canWriteOtNote(base)).toBe(true);
    expect(canWriteOtNote({ ...base, check_out: "2026-12-20T05:10:00Z" })).toBe(false);
    expect(canWriteOtNote({ ...base, check_out: null })).toBe(false);
    expect(canWriteOtNote({ ...base, assignment_id: null })).toBe(false);
    expect(canWriteOtNote({ ...base, ot_reason: "ok", ot_minutes: 12 })).toBe(false);
  });
});

describe("overtime reason optional (Owner 2026-12-20)", () => {
  it("fills a standard text when the manager writes none", async () => {
    const { otReasonText, isDefaultOtReason } = await import("@/lib/attendance");
    expect(otReasonText(30, " ")).toBe("Quản lý duyệt tăng ca");
    expect(otReasonText(0, "")).toBe("Quản lý không tính tăng ca");
    expect(otReasonText(30, "dọn kho")).toBe("dọn kho");
    expect(isDefaultOtReason("Quản lý duyệt tăng ca")).toBe(true);
    expect(isDefaultOtReason("dọn kho")).toBe(false);
  });
});

describe("login keeps the scanned QR page (SQL 48)", () => {
  it("only allows in-app paths", async () => {
    const { safeNext } = await import("@/lib/phone-login");
    expect(safeNext("/cham-cong?c=abc.123.def")).toBe("/cham-cong?c=abc.123.def");
    expect(safeNext("//evil.com")).toBeUndefined();
    expect(safeNext("https://evil.com")).toBeUndefined();
    expect(safeNext("/\\evil.com")).toBeUndefined();
    expect(safeNext("/login?next=/x")).toBeUndefined();
    expect(safeNext(undefined)).toBeUndefined();
  });
});

describe("Hủy trừ điểm without a note (Owner 2026-12-20)", () => {
  it("accepts an empty note", async () => {
    const { cancelInput, CANCEL_DEFAULT_REASON } = await import("@/lib/performance");
    const base = { id: "11111111-1111-4111-8111-111111111111", expected_updated_at: "x" };
    expect(cancelInput.safeParse({ ...base, reason: "" }).success).toBe(true);
    expect(CANCEL_DEFAULT_REASON.length).toBeGreaterThan(0);
  });
});

describe("Đã xin phép, không trừ điểm (Owner 2027-01-02)", () => {
  it("only on reports the app filed for registering nothing", async () => {
    const { isAutoNoRegistration } = await import("@/lib/performance");
    const v = (description: string, violation_name: string) => ({
      description,
      rule_snapshot: { violation_name, severity: "V1", point_deduction: 5 },
    });
    const auto = "Hệ thống tự ghi: không đăng ký ca nào cho tuần 04/01–10/01";
    expect(isAutoNoRegistration(v(auto, "Không đăng ký ca đúng hạn"))).toBe(true);
    expect(isAutoNoRegistration(v("Quên đăng ký", "Không đăng ký ca đúng hạn"))).toBe(false);
    expect(isAutoNoRegistration(v(auto, "Đi muộn 11–15 phút"))).toBe(false);
  });
});

describe("month table (Owner 2026-12-22)", () => {
  it("adds up a person's month", async () => {
    const { monthTable, shortHours } = await import("@/lib/attendance");
    const rec = (o: object) => ({
      id: "r",
      employee_id: "e1",
      check_in: "x",
      check_out: "y",
      assignment_id: "a",
      paid_minutes: 300,
      late: false,
      late_minutes: 0,
      forgot_out: false,
      corrections: [],
      ...o,
    });
    const shift = (o: object) => ({
      assignment_id: "a",
      employee_id: "e1",
      name: "An",
      shift_name: "Ca Sáng",
      start: "07:00",
      end: "12:00",
      started: true,
      ended: true,
      ...o,
    });
    const rows = monthTable([
      {
        date: "2026-12-01",
        shifts: [
          shift({ record: rec({ late: true, late_minutes: 20, late_status: "unexcused" }) }),
        ],
        unscheduled: [],
        employees: [],
      },
      { date: "2026-12-02", shifts: [shift({ record: null })], unscheduled: [], employees: [] },
      {
        date: "2026-12-03",
        shifts: [shift({ record: null, leave_reason: "ốm" })],
        unscheduled: [],
        employees: [],
      },
    ] as never);
    expect(rows).toHaveLength(1);
    expect(rows[0]!.total.minutes).toBe(300);
    expect(rows[0]!.total.lateUnexcused).toBe(1);
    expect(rows[0]!.total.absent).toBe(1);
    expect(rows[0]!.total.leave).toBe(1);
    expect(rows[0]!.cells["2026-12-02"]!.pending).toBe(true);
    expect(shortHours(450)).toBe("7,5");
  });
});

describe("reason required for Ra ca past 10 minutes (SQL 50)", () => {
  it("asks only above the limit", async () => {
    const { outNeedsNote, punchInput } = await import("@/lib/attendance");
    expect(outNeedsNote({ out_outside: 11, note_after: 10 })).toBe(true);
    expect(outNeedsNote({ out_outside: 10, note_after: 10 })).toBe(false);
    expect(outNeedsNote({})).toBe(false);
    expect(outNeedsNote(null)).toBe(false);
    expect(punchInput.safeParse({ code: "a.1.b", action: "out", note: "x" }).success).toBeTypeOf(
      "boolean",
    );
  });
});

describe("early leave (SQL 51)", () => {
  it("asks the reason when leaving more than 10 minutes early", async () => {
    const { outNeedsNote, outIsEarly, pendingOf } = await import("@/lib/attendance");
    expect(outNeedsNote({ out_early: 11, note_after: 10 })).toBe(true);
    expect(outIsEarly({ out_early: 11, note_after: 10 })).toBe(true);
    expect(outIsEarly({ out_early: 10, note_after: 10 })).toBe(false);
    // SQL 110: from 1 minute on; extra time outside the shift keeps its 10 minutes.
    expect(outIsEarly({ out_early: 1, note_after: 10, early_after: 0 })).toBe(true);
    expect(outNeedsNote({ out_early: 1, note_after: 10, early_after: 0 })).toBe(true);
    expect(outNeedsNote({ out_early: 0, note_after: 10, early_after: 0 })).toBe(false);
    expect(outNeedsNote({ out_outside: 10, note_after: 10, early_after: 0 })).toBe(false);
    const rec = {
      id: "r",
      check_in: "2026-12-22T00:00:00Z",
      check_out: "2026-12-22T07:30:00Z",
      assignment_id: "a",
      paid_minutes: 450,
      late: false,
      late_minutes: 0,
      forgot_out: false,
      early: true,
      early_minutes: 30,
      early_status: null,
      early_note: "ốm",
      corrections: [],
    };
    const day = {
      date: "2026-12-22",
      shifts: [
        {
          name: "A",
          shift_name: "Full sáng",
          start: "07:00",
          end: "15:00",
          ended: true,
          record: rec,
        },
      ],
      unscheduled: [],
    };
    const items = pendingOf(day as never);
    expect(items.some((i) => i.what.includes("về sớm 30 phút"))).toBe(true);
    expect(
      pendingOf({
        ...day,
        shifts: [{ ...day.shifts[0], record: { ...rec, early_status: "excused" } }],
      } as never).some((i) => i.what.includes("về sớm")),
    ).toBe(false);
  });
});

describe("unfinished checklist work at Ra ca (SQL 61)", () => {
  it("needs a reason, and words for Lý do khác", async () => {
    const { reasonMissing, punchInput } = await import("@/lib/attendance");
    expect(reasonMissing(undefined)).toBe(true);
    expect(reasonMissing({ note: "đông" })).toBe(true);
    expect(reasonMissing({ reason: "busy", note: "" })).toBe(false);
    expect(reasonMissing({ reason: "other", note: "  " })).toBe(true);
    expect(reasonMissing({ reason: "other", note: "Mất điện" })).toBe(false);
    const send = (reason: string) =>
      punchInput.safeParse({
        code: `${id}.1.0123456789abcdef`,
        action: "out",
        reasons: [{ task: id, reason, note: "" }],
      }).success;
    expect([send("busy"), send("lazy")]).toEqual([true, false]);
  });
});
