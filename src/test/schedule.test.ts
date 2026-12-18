import { describe, expect, it } from "vitest";
import {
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
