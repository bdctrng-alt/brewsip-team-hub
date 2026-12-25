import { describe, expect, it } from "vitest";
import { hourLabel, pickKey, type Assignment, type ScheduleWeek } from "@/lib/schedule";
import {
  dayGaps,
  monthHours,
  needsInput,
  needsOn,
  suggestWeek,
  whoToAsk,
  workingSpans,
  type SchedulePlan,
  type StaffingNeed,
} from "@/lib/staffing";

const need = (start: string, end: string, want: number, min: number): StaffingNeed => ({
  days: [1, 2, 3, 4, 5, 6, 7],
  start,
  end,
  want,
  min,
});
// Owner's numbers for Cát Linh, 2026-12-25.
const needs = [
  need("07:00", "08:00", 2, 1),
  need("08:00", "16:00", 2, 2),
  need("16:00", "18:00", 1, 1),
  need("18:00", "22:00", 2, 1),
];
const SHIFTS: Record<string, [string, string]> = {
  sang: ["07:00", "12:00"],
  chieu: ["12:00", "17:00"],
  toi: ["17:00", "22:00"],
  toi6: ["18:00", "22:00"],
  fullS: ["07:00", "14:30"],
  fullT: ["14:30", "22:00"],
  hc: ["08:00", "16:00"],
};
const WEEK = "2027-01-04";
const MON = WEEK;
/** regs: person → day → shifts ticked */
function week(regs: Record<string, Record<string, string[]>>, saved: Assignment[] = []) {
  const people = Object.keys(regs);
  return {
    week_start: WEEK,
    shift_types: Object.entries(SHIFTS).map(([id, [start, end]], sort) => ({
      id,
      name: id,
      start,
      end,
      sort,
      active: true,
    })),
    employees: people.map((id) => ({ id, name: id, code: null, position: null })),
    registrations: people.flatMap((employee_id) =>
      Object.entries(regs[employee_id]!).flatMap(([date, ids]) =>
        ids.map((shift_type_id) => ({ employee_id, date, shift_type_id })),
      ),
    ),
    assignments: saved,
  } as unknown as ScheduleWeek;
}
const plan = (
  hours: Record<string, number>,
  list = needs,
  extra: Partial<SchedulePlan["people"][number]> = {},
): SchedulePlan => ({
  needs: list,
  people: Object.entries(hours).map(([employee_id, h]) => ({
    employee_id,
    start_date: null,
    hours: { "2027-01": h },
    busy: [],
    ...extra,
  })),
});
const saved = (employee_id: string, shift: string, leave: string | null = null): Assignment => ({
  id: employee_id + shift,
  employee_id,
  date: MON,
  shift_type_id: shift,
  shift_name: shift,
  start: SHIFTS[shift]![0],
  end: SHIFTS[shift]![1],
  extra: false,
  seen: true,
  leave_reason: leave,
});
const run = (d: ScheduleWeek, p: SchedulePlan, picks = new Set<string>(), today = "2027-01-01") =>
  suggestWeek(d, p, picks, today).map((x) => `${x.employee_id}:${x.shift_type_id}`);
const ALL = ["sang", "chieu", "toi"];

describe("số người cần", () => {
  it("mỗi ngày dùng số của nhóm có ngày đó", () => {
    const on = (days: number[], n: StaffingNeed) => ({ ...n, days });
    const week = needs.map((n) => on([1, 2, 3, 4], n));
    const friday = on([5, 6], need("09:00", "22:00", 3, 2));
    const all = [...week, friday];
    expect(needsOn("2027-01-07", all)).toEqual(week); // Thứ 5
    expect(needsOn("2027-01-08", all)).toEqual([friday]);
    expect(needsOn("2027-01-09", all)).toEqual([friday]);
    expect(needsOn("2027-01-10", all)).toEqual([]);
    expect(dayGaps("2027-01-10", all, [])).toEqual([]);
  });
  it("chỉ ra giờ thiếu, gộp khung liền nhau", () => {
    const at = (s: string) => ({ start: SHIFTS[s]![0], end: SHIFTS[s]![1] });
    expect(dayGaps(MON, needs, ["fullS", "hc", "fullT"].map(at))).toEqual([
      { date: MON, start: "07:00", end: "08:00", have: 1, want: 2, min: 1 },
      { date: MON, start: "18:00", end: "22:00", have: 1, want: 2, min: 1 },
    ]);
    expect(dayGaps(MON, needs, [])).toHaveLength(4);
  });
  it("từ chối số sai và khung trùng giờ", () => {
    const ok = (items: unknown[]) =>
      needsInput.safeParse({ store: "54e7b1bc-f6f9-496b-9cab-fd12bb207316", items }).success;
    expect(ok(needs)).toBe(true);
    expect(ok([need("07:00", "12:00", 1, 2)])).toBe(false);
    expect(ok([need("07:00", "12:00", 2, 1), need("11:00", "13:00", 2, 1)])).toBe(false);
    expect(ok([need("12:00", "07:00", 2, 1)])).toBe(false);
    const on = (days: number[]) => ({ ...need("07:00", "12:00", 2, 1), days });
    expect(ok([on([1, 2]), on([3])])).toBe(true);
    expect(ok([on([1, 2]), on([2, 3])])).toBe(false);
    expect(ok([on([])])).toBe(false);
    expect(ok([on([8])])).toBe(false);
    expect(ok([need("07:00", "12:00", NaN, 1)])).toBe(false);
  });
  it("viết giờ gọn", () =>
    expect([hourLabel("07:00"), hourLabel("14:30")]).toEqual(["7h", "14h30"]));
});

describe("gợi ý lịch", () => {
  it("đủ người đăng ký thì xếp đủ số muốn có, không ai trùng giờ", () => {
    const d = week(Object.fromEntries(["a", "b", "c", "d", "e"].map((p) => [p, { [MON]: ALL }])));
    const picks = new Set(suggestWeek(d, plan({}), new Set(), "2027-01-01").map(pickKey));
    expect(dayGaps(MON, needs, workingSpans(d, picks))).toEqual([]);
  });
  it("không xếp ai vào giờ người đó không đăng ký", () => {
    const d = week({ a: { [MON]: ["sang"] }, b: { [MON]: ["toi6"] }, c: {} });
    expect(run(d, plan({ a: 0, b: 90, c: 0 })).sort()).toEqual(["a:sang", "b:toi6"]);
  });
  it("tối chỉ một người đăng ký thì xếp một người", () => {
    const d = week({ a: { [MON]: ["toi"] } });
    expect(run(d, plan({ a: 0 }))).toEqual(["a:toi"]);
  });
  it("ai ít giờ hơn trong tháng được xếp trước", () => {
    const one = [need("07:00", "12:00", 1, 1)];
    const d = week({ a: { [MON]: ["sang"] }, b: { [MON]: ["sang"] } });
    expect(run(d, plan({ a: 60, b: 20 }, one))).toEqual(["b:sang"]);
    expect(run(d, plan({ a: 20, b: 60 }, one))).toEqual(["a:sang"]);
  });
  it("chia đều trong tuần khi giờ tháng bằng nhau", () => {
    const one = [need("07:00", "12:00", 1, 1)];
    const days = ["2027-01-04", "2027-01-05", "2027-01-06", "2027-01-07"];
    const free = Object.fromEntries(days.map((x) => [x, ["sang"]]));
    const got = run(week({ a: free, b: free }), plan({}, one));
    expect(got.filter((x) => x === "a:sang")).toHaveLength(2);
    expect(got).toHaveLength(4);
  });
  it("người mới vào giữa tháng không bị dồn hết ca để bù", () => {
    const one = [need("07:00", "12:00", 1, 1)];
    const days = ["2027-01-18", "2027-01-19", "2027-01-20", "2027-01-21"];
    const free = Object.fromEntries(days.map((x) => [x, ["sang"]]));
    const d = { ...week({ a: free, b: free }), week_start: "2027-01-18" };
    const p = plan({ a: 60, b: 0 }, one);
    p.people[1]!.start_date = "2027-01-18";
    expect(run(d, p).filter((x) => x === "b:sang")).toHaveLength(2);
  });
  it("giữ nguyên ca quản lý đã xếp, chỉ thêm chỗ còn thiếu", () => {
    const one = [need("07:00", "12:00", 1, 1), need("17:00", "22:00", 1, 1)];
    const d = week({ a: { [MON]: ALL }, b: { [MON]: ALL } });
    const mine = new Set([pickKey({ employee_id: "a", date: MON, shift_type_id: "sang" })]);
    expect(run(d, plan({ a: 90, b: 0 }, one), mine)).toEqual(["b:toi"]);
  });
  it("quản lý bắt buộc một người: tính lại quanh người đó, kể cả người không đăng ký", () => {
    const one = [need("07:00", "12:00", 1, 1)];
    const d = week({ a: { [MON]: ["sang"] }, b: { [MON]: ["sang"] }, c: {} });
    const p = plan({ a: 0, b: 90, c: 0 }, one);
    expect(run(d, p)).toEqual(["a:sang"]);
    for (const who of ["b", "c"])
      expect(
        run(d, p, new Set([pickKey({ employee_id: who, date: MON, shift_type_id: "sang" })])),
      ).toEqual([]);
  });
  it("ca gợi ý quản lý đã bỏ thì không gợi ý lại người đó giờ đó", () => {
    const one = [need("07:00", "12:00", 1, 1)];
    const d = week({ a: { [MON]: ["sang", "chieu"] }, b: { [MON]: ["sang"] } });
    const no = new Set([pickKey({ employee_id: "a", date: MON, shift_type_id: "sang" })]);
    const got = suggestWeek(d, plan({ a: 0, b: 90 }, one), new Set(), "2027-01-01", no);
    expect(got.map((x) => `${x.employee_id}:${x.shift_type_id}`)).toEqual(["b:sang"]);
  });
  it("người đang nghỉ phép không tính là có mặt và không bị xếp", () => {
    const one = [need("07:00", "12:00", 1, 1)];
    const d = week({ a: { [MON]: ["sang"] }, b: { [MON]: ["sang"] } }, [saved("a", "sang", "Ốm")]);
    expect(run(d, plan({ a: 0, b: 90 }, one), new Set([pickKey(saved("a", "sang"))]))).toEqual([
      "b:sang",
    ]);
  });
  it("không xếp trùng ca ở cửa hàng khác, không đụng ngày đã qua hoặc hôm nay", () => {
    const one = [need("07:00", "12:00", 1, 1)];
    const d = week({ a: { [MON]: ["sang"] } });
    const busy = [{ date: MON, start: "08:00", end: "14:00" }];
    expect(run(d, plan({ a: 0 }, one, { busy }))).toEqual([]);
    expect(run(d, plan({ a: 0 }, one), new Set(), MON)).toEqual([]);
  });
  it("chỉ xếp cả ngày dài khi dưới mức ít nhất", () => {
    const d = week({ a: { [MON]: ALL } });
    const from = (min: number) => [need("07:00", "12:00", 1, 1), need("12:00", "17:00", 1, min)];
    expect(run(d, plan({ a: 0 }, from(0)))).toHaveLength(1);
    expect(run(d, plan({ a: 0 }, from(1))).sort()).toEqual(["a:chieu", "a:sang"]);
  });
});

describe("nên hỏi ai", () => {
  it("bỏ người bận, có đăng ký trước, rồi ít giờ trước", () => {
    const d = week({
      a: {},
      b: { "2027-01-05": ["sang"] },
      c: { [MON]: ["toi"] },
      e: { [MON]: ["toi"] },
    });
    const p = plan({ a: 0, b: 10, c: 70, e: 0 });
    const picks = new Set([pickKey({ employee_id: "e", date: MON, shift_type_id: "toi" })]);
    const gap = { date: MON, start: "18:00", end: "22:00", have: 1, want: 2, min: 1 };
    expect(whoToAsk(d, p, picks, gap).map((x) => x.employee_id)).toEqual(["c", "b", "a"]);
    expect(monthHours(d, p, picks, "2027-01").get("e")).toBe(5);
  });
});
