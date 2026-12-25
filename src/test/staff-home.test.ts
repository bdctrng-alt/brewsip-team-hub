import { describe, expect, it } from "vitest";
import { isFrontline, type Access, type StoreRole } from "@/lib/access";
import type { AttendanceRecord } from "@/lib/attendance";
import { navFor } from "@/lib/nav";
import type { MyShift } from "@/lib/schedule";
import { nextPunch, todayLines } from "@/lib/staff-home";

const access = (...roles: StoreRole["role"][]): Access => ({
  userId: "u",
  active: true,
  owner: false,
  stores: roles.map((_, i) => ({ id: `s${i}`, store_name: `S${i}`, is_active: true })),
  storeRoles: roles.map((role, i) => ({ store_id: `s${i}`, role, can_view_compensation: false })),
});
const shift = (id: string, start: string, end: string, leave: string | null = null): MyShift => ({
  id,
  extra: false,
  seen: true,
  date: "2026-12-23",
  store_id: "s0",
  store_name: "S0",
  shift_name: "Ca Sáng",
  start,
  end,
  leave_reason: leave,
});
const punch = (assignment_id: string | null, inAt: string, outAt: string | null) =>
  ({
    id: `r${assignment_id}`,
    assignment_id,
    shift_name: null,
    check_in: `2026-12-23T${inAt}:00+07:00`,
    check_out: outAt && `2026-12-23T${outAt}:00+07:00`,
  }) as AttendanceRecord;

describe("who gets the short home and menu", () => {
  it("Nhân viên and Trưởng ca only, at every store", () => {
    expect(isFrontline(access("staff"))).toBe(true);
    expect(isFrontline(access("shift_leader", "staff"))).toBe(true);
    expect(isFrontline(access("staff", "manager"))).toBe(false);
    expect(isFrontline(access("operating_partner"))).toBe(false);
    expect(isFrontline({ ...access("staff"), owner: true })).toBe(false);
    expect(isFrontline(null)).toBe(false);
  });
  it("moves pages under Thêm without losing any", () => {
    const staff = navFor(access("staff"));
    expect(staff.main.map((i) => i.title)).toEqual([
      "Tổng quan",
      "Lịch làm",
      "Chấm công",
      "Checklist ca",
      "Kho hàng",
      "Bảng lương",
    ]);
    expect(staff.more.map((i) => i.title)).toEqual([
      "Nhân sự",
      "Đào tạo",
      "Vi phạm",
      "KPI & Thưởng",
      "Lịch sử đánh giá",
    ]);
    expect(navFor(access("manager")).more).toEqual([]);
  });
});

describe("Ca hôm nay", () => {
  const s = [shift("a", "07:00", "12:00")];
  const state = (r: AttendanceRecord[], now: string, list = s) => {
    const lines = todayLines(list, r, now);
    return [lines.map((l) => l.text), nextPunch(lines, list, now)];
  };
  it("follows the shift from Vào ca to Ra ca", () => {
    expect(state([], "06:50")).toEqual([["Chưa Vào ca"], "Vào ca"]);
    expect(state([punch("a", "07:02", null)], "09:00")).toEqual([["Đã Vào ca 07:02"], "Ra ca"]);
    expect(state([punch("a", "07:02", null)], "12:05")).toEqual([
      ["Đã Vào ca 07:02 · hết giờ ca, nhớ Ra ca"],
      "Ra ca",
    ]);
    expect(state([punch("a", "07:02", "12:01")], "12:05")).toEqual([
      ["Đã Vào ca 07:02 · Ra ca 12:01"],
      null,
    ]);
  });
  it("asks for nothing after a missed shift or on leave", () => {
    expect(state([], "12:00")).toEqual([["Hết ca, không có giờ Vào ca"], null]);
    expect(state([], "06:00", [shift("a", "07:00", "12:00", "ốm")])).toEqual([["Nghỉ phép"], null]);
  });
  it("lists a punch outside the schedule", () => {
    const lines = todayLines([], [punch(null, "18:00", null)], "19:00");
    expect(lines.map((l) => l.title)).toEqual(["Ngoài lịch"]);
    expect(nextPunch(lines, [], "19:00")).toBe("Ra ca");
  });
});
