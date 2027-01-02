import { describe, expect, it } from "vitest";
import type { ScheduleWeek } from "@/lib/schedule";
import { weekImageRows } from "@/lib/schedule-image";

const shift = (employee_id: string, date: string, start: string, end: string, more = {}) => ({
  id: `${employee_id}${date}${start}`,
  employee_id,
  date,
  shift_type_id: start,
  shift_name: `Ca ${start}`,
  start,
  end,
  extra: false,
  seen: true,
  ...more,
});
const week = {
  week_start: "2027-01-04",
  status: "published",
  employees: [
    { id: "b", name: "Lâm", code: null, position: "Barista" },
    { id: "a", name: "Quang", code: null, position: null },
    { id: "c", name: "Không có ca", code: null, position: null },
  ],
  assignments: [
    shift("a", "2027-01-10", "18:00", "22:00"),
    shift("b", "2027-01-09", "17:00", "22:00"),
    shift("b", "2027-01-09", "07:00", "12:00"),
    shift("b", "2027-01-04", "12:00", "17:00", { leave_reason: "Đi khám bệnh" }),
  ],
} as unknown as ScheduleWeek;

describe("ảnh lịch làm cả tuần", () => {
  const rows = weekImageRows(week);
  it("has all 7 days, Saturday and Sunday included, in the manager's order", () => {
    expect(rows.map((r) => r.name)).toEqual(["Lâm", "Quang"]);
    expect(rows.every((r) => r.cells.length === 7)).toBe(true);
    expect(rows[0]!.cells[5]!.map((s) => s.time)).toEqual(["07:00 – 12:00", "17:00 – 22:00"]);
    expect(rows[1]!.cells[6]!.map((s) => s.part)).toEqual(["toi"]);
  });
  it("marks leave without giving the reason", () => {
    expect(rows[0]!.cells[0]).toEqual([{ name: "Ca 12:00", time: "Nghỉ phép", part: "leave" }]);
    expect(JSON.stringify(rows)).not.toContain("khám");
  });
});
