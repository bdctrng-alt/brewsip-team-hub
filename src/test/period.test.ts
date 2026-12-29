import { expect, it } from "vitest";
import { monthsOf, periodOf, periodRange } from "@/lib/period";

it("today, this week (Monday to Sunday), this month, last month", () => {
  const d = "2026-12-29";
  expect(periodRange("today", d)).toEqual({ from: d, to: d });
  expect(periodRange("week", d)).toEqual({ from: "2026-12-28", to: "2027-01-03" });
  expect(periodRange("month", d)).toEqual({ from: "2026-12-01", to: "2026-12-31" });
  expect(periodRange("last_month", d)).toEqual({ from: "2026-11-01", to: "2026-11-30" });
  expect(periodRange("last_month", "2027-03-31")).toEqual({ from: "2027-02-01", to: "2027-02-28" });
  expect(periodRange("last_month", "2027-01-05")).toEqual({ from: "2026-12-01", to: "2026-12-31" });
});
it("knows its own choices and the months they touch", () => {
  const d = "2026-12-29";
  expect(periodOf(periodRange("week", d), d)).toBe("week");
  expect(periodOf({ from: "2026-12-02", to: d }, d)).toBeUndefined();
  expect(monthsOf(periodRange("week", d))).toEqual(["2026-12", "2027-01"]);
  expect(monthsOf(periodRange("last_month", d))).toEqual(["2026-11"]);
});
