import { describe, expect, it } from "vitest";
import {
  addDays,
  parseMoney,
  periodRange,
  summarize,
  type ShiftRevenueRangeRow,
} from "@/lib/shift-revenue";

describe("Doanh thu ca (SQL 96)", () => {
  it("moves a day back and forth across months and years", () => {
    expect(addDays("2026-12-31", 1)).toBe("2027-01-01");
    expect(addDays("2027-03-01", -1)).toBe("2027-02-28");
  });
  it("weeks start on Monday; this week/month stop at today", () => {
    // 28/12/2026 is a Monday.
    expect(periodRange("this-week", "2026-12-30")).toEqual({
      from: "2026-12-28",
      to: "2026-12-30",
    });
    expect(periodRange("last-week", "2026-12-28")).toEqual({
      from: "2026-12-21",
      to: "2026-12-27",
    });
    expect(periodRange("this-month", "2027-01-05")).toEqual({
      from: "2027-01-01",
      to: "2027-01-05",
    });
    expect(periodRange("last-month", "2027-01-05")).toEqual({
      from: "2026-12-01",
      to: "2026-12-31",
    });
    expect(periodRange("this-week", "2027-01-03")).toEqual({
      from: "2026-12-28",
      to: "2027-01-03",
    });
  });
  it("adds up approved figures of one part or the whole day; waiting ones apart", () => {
    const rows: ShiftRevenueRangeRow[] = [
      {
        date: "2027-01-01",
        slot: "morning",
        shift: "Ca sáng",
        revenue: 4_500_000,
        status: "approved",
        target: 4_000_000,
      },
      {
        date: "2027-01-01",
        slot: "afternoon",
        shift: "Ca chiều",
        revenue: 3_000_000,
        status: "approved",
        target: 4_000_000,
      },
      {
        date: "2027-01-01",
        slot: "evening",
        shift: "Ca tối",
        revenue: null,
        status: null,
        target: 2_000_000,
      },
      {
        date: "2027-01-02",
        slot: "morning",
        shift: "Ca sáng",
        revenue: 3_500_000,
        status: "approved",
        target: 4_000_000,
      },
      {
        date: "2027-01-02",
        slot: "afternoon",
        shift: "Ca chiều",
        revenue: 9_000_000,
        status: "pending",
        target: 4_000_000,
      },
    ];
    expect(summarize(rows, "all")).toEqual({
      total: 11_000_000,
      typed: 3,
      pending: 1,
      missing: 1,
      reached: 1,
      average: 3_666_667,
    });
    expect(summarize(rows, "morning")).toEqual({
      total: 8_000_000,
      typed: 2,
      pending: 0,
      missing: 0,
      reached: 1,
      average: 4_000_000,
    });
    expect(summarize(rows, "evening").average).toBeNull();
  });
  it("reads money typed with dots", () => {
    expect(parseMoney("4.200.000")).toBe(4_200_000);
    expect(parseMoney("")).toBeNull();
    expect(parseMoney("4,2tr")).toBe("bad");
  });
});
