import { describe, expect, it } from "vitest";
import {
  daysOffRuns,
  runLabel,
  addDays,
  dayLabel,
  isoWeekday,
  overlaps,
  registrationInput,
  shiftHours,
  shiftTypeInput,
  weekDays,
  weekInput,
  weekStartOf,
  shiftState,
  initials,
  gridDayLabel,
  isRegisterReminderDay,
  needsRegistration,
  nextWeekOf,
  type ScheduleWeek,
} from "@/lib/schedule";

const store = "54e7b1bc-f6f9-496b-9cab-fd12bb207316";

describe("lịch làm: ngày và tuần", () => {
  it("tuần bắt đầu từ thứ Hai", () => {
    expect(isoWeekday("2026-12-21")).toBe(1);
    expect(isoWeekday("2026-12-27")).toBe(7);
    expect(weekStartOf("2026-12-17")).toBe("2026-12-14");
    expect(weekStartOf("2026-12-20")).toBe("2026-12-14");
    expect(weekStartOf("2026-12-21")).toBe("2026-12-21");
    expect(weekStartOf("2027-01-01")).toBe("2026-12-28");
  });
  it("7 ngày qua cuối năm", () => {
    expect(weekDays("2026-12-28")).toEqual([
      "2026-12-28",
      "2026-12-29",
      "2026-12-30",
      "2026-12-31",
      "2027-01-01",
      "2027-01-02",
      "2027-01-03",
    ]);
    expect(addDays("2026-12-21", -7)).toBe("2026-12-14");
    expect(dayLabel("2026-12-21")).toBe("Thứ Hai 21/12");
  });
  it("độ dài ca và trùng giờ", () => {
    expect(shiftHours("07:00", "14:30")).toBe(7.5);
    expect(shiftHours("12:00", "19:00")).toBe(7);
    expect(overlaps({ start: "07:00", end: "12:00" }, { start: "12:00", end: "18:00" })).toBe(
      false,
    );
    expect(overlaps({ start: "07:00", end: "12:00" }, { start: "07:00", end: "15:00" })).toBe(true);
    expect(overlaps({ start: "08:00", end: "16:00" }, { start: "15:00", end: "23:00" })).toBe(true);
  });
});

describe("lịch làm: kiểm tra dữ liệu gửi đi", () => {
  it("chỉ nhận tuần bắt đầu thứ Hai", () => {
    expect(weekInput.safeParse({ store, week: "2026-12-21" }).success).toBe(true);
    expect(weekInput.safeParse({ store, week: "2026-12-22" }).success).toBe(false);
  });
  it("khung ca: kết thúc phải sau bắt đầu", () => {
    const base = { id: null, store, name: "Ca Sáng", sort: 1, active: true };
    expect(shiftTypeInput.safeParse({ ...base, start: "07:00", end: "12:00" }).success).toBe(true);
    expect(shiftTypeInput.safeParse({ ...base, start: "12:00", end: "07:00" }).success).toBe(false);
    expect(shiftTypeInput.safeParse({ ...base, start: "7h", end: "12:00" }).success).toBe(false);
    expect(
      shiftTypeInput.safeParse({ ...base, name: " ", start: "07:00", end: "12:00" }).success,
    ).toBe(false);
  });
  it("đăng ký ca: ô ngày + ca", () => {
    const ok = registrationInput.safeParse({
      store,
      week: "2026-12-21",
      employee: null,
      items: [{ date: "2026-12-21", shift_type_id: store }],
    });
    expect(ok.success).toBe(true);
  });
});

describe("lịch làm: rảnh theo các ca đã đăng ký", () => {
  const sang = { start: "07:00", end: "12:00" };
  const chieu = { start: "12:00", end: "18:00" };
  const toi = { start: "18:00", end: "23:00" };
  it("Sáng + Chiều + Tối = rảnh cả ngày", async () => {
    const { coveredBy } = await import("@/lib/schedule");
    expect(coveredBy({ start: "07:00", end: "15:00" }, [toi, sang, chieu])).toBe(true);
    expect(coveredBy({ start: "15:00", end: "23:00" }, [sang, chieu, toi])).toBe(true);
    expect(coveredBy({ start: "08:00", end: "16:00" }, [sang, chieu])).toBe(true);
  });
  it("thiếu giờ thì không tính là rảnh", async () => {
    const { coveredBy } = await import("@/lib/schedule");
    expect(coveredBy({ start: "07:00", end: "15:00" }, [sang])).toBe(false);
    expect(coveredBy({ start: "07:00", end: "23:00" }, [sang, toi])).toBe(false);
    expect(coveredBy(sang, [])).toBe(false);
    expect(coveredBy(sang, [sang])).toBe(true);
  });
});

describe("week grid helpers (Owner 2026-12-18)", () => {
  const base = { started: true, ended: true, leave_reason: null };
  const rec = (i: string | null, o: string | null, late = false, forgot_out = false) => ({
    check_in: i,
    check_out: o,
    late,
    forgot_out,
  });
  it("colours each shift by what happened", () => {
    expect(shiftState({ ...base, started: false, ended: false, record: null })).toBe("upcoming");
    expect(shiftState({ ...base, record: null })).toBe("absent");
    expect(shiftState({ ...base, leave_reason: "Ốm", record: null })).toBe("leave");
    expect(shiftState({ ...base, ended: false, record: rec("x", null) })).toBe("working");
    // Up to 10 minutes past the end the database does not say "quên Ra ca" yet (SQL 116).
    expect(shiftState({ ...base, record: rec("x", null) })).toBe("working");
    expect(shiftState({ ...base, record: rec("x", null, false, true) })).toBe("open");
    expect(shiftState({ ...base, record: rec("x", "y") })).toBe("ontime");
    expect(shiftState({ ...base, record: rec("x", "y", true) })).toBe("late");
  });
  it("makes initials and short day labels", () => {
    expect(initials("Trang Bùi")).toBe("TB");
    expect(initials("Nguyễn Văn Lâm")).toBe("VL");
    expect(initials("Quang")).toBe("QU");
    expect(gridDayLabel("2026-12-14")).toBe("TH 2 14/12");
    expect(gridDayLabel("2026-12-20")).toBe("CN 20/12");
  });
});

describe("moveItem (thứ tự nhân viên)", () => {
  it("swaps with the neighbour and leaves the ends alone", async () => {
    const { moveItem } = await import("@/lib/schedule");
    expect(moveItem(["a", "b", "c"], 1, -1)).toEqual(["b", "a", "c"]);
    expect(moveItem(["a", "b", "c"], 1, 1)).toEqual(["a", "c", "b"]);
    const l = ["a", "b"];
    expect(moveItem(l, 0, -1)).toBe(l);
    expect(moveItem(l, 1, 1)).toBe(l);
  });
});

describe("nhắc đăng ký ca tuần sau", () => {
  const week: ScheduleWeek = {
    week_start: "2026-12-28",
    deadline: "2026-12-25T16:59:59Z",
    registration_open: true,
    can_manage: false,
    my_employee_id: "me",
    status: "draft",
    published_at: null,
    updated_at: null,
    shift_types: [
      { id: "s1", name: "Ca Sáng", start: "07:00", end: "12:00", sort: 1, active: true },
    ],
    employees: [],
    registrations: [],
    assignments: [],
  };
  it("chỉ nhắc vào thứ Năm và thứ Sáu, cho tuần kế tiếp", () => {
    expect(weekDays("2026-12-21").filter(isRegisterReminderDay)).toEqual([
      "2026-12-24",
      "2026-12-25",
    ]);
    expect(nextWeekOf("2026-12-25")).toBe("2026-12-28");
    expect(nextWeekOf("2027-01-01")).toBe("2027-01-04");
  });
  it("nhắc khi chưa đăng ký ca nào", () => {
    expect(needsRegistration(week)).toBe(true);
    const mine = { employee_id: "me", date: "2026-12-28", shift_type_id: "s1" };
    expect(needsRegistration({ ...week, registrations: [mine] })).toBe(false);
    expect(needsRegistration({ ...week, registrations: [{ ...mine, employee_id: "other" }] })).toBe(
      true,
    );
  });
  it("không nhắc khi không đăng ký được", () => {
    expect(needsRegistration({ ...week, registration_open: false })).toBe(false);
    expect(needsRegistration({ ...week, my_employee_id: null })).toBe(false);
    expect(needsRegistration({ ...week, shift_types: [] })).toBe(false);
  });
});

describe("trống từ 3 ngày liền khi đăng ký ca (SQL 77)", () => {
  const week = "2026-12-28";
  const days = (...n: number[]) => new Set(n.map((i) => addDays(week, i)));
  it("chọn thứ Hai đến thứ Tư thì thứ Năm đến Chủ Nhật phải báo", () => {
    const runs = daysOffRuns(week, week, days(0, 1, 2), 3);
    expect(runs).toEqual([{ from: "2026-12-31", to: "2027-01-03" }]);
    expect(runLabel(runs[0]!)).toBe("4 ngày liên tiếp (Thứ Năm 31/12 đến Chủ Nhật 03/01)");
  });
  it("2 ngày liền thì không cần", () => {
    expect(daysOffRuns(week, week, days(0, 3, 6), 3)).toEqual([]);
  });
  it("tính nối từ cuối tuần trước, nhưng không báo lại chuỗi chỉ nằm ở tuần trước", () => {
    expect(daysOffRuns(week, "2026-12-26", days(1, 3, 5), 3)).toEqual([
      { from: "2026-12-26", to: "2026-12-28" },
    ]);
    expect(daysOffRuns(week, "2026-12-24", days(0, 2, 4, 6), 3)).toEqual([]);
  });
  it("không đăng ký ngày nào", () => {
    expect(daysOffRuns(week, week, new Set(), 3)).toEqual([{ from: week, to: "2027-01-03" }]);
  });
});
