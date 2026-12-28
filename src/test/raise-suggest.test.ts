import { beforeEach, describe, expect, it, vi } from "vitest";
const caller = vi.hoisted(() => vi.fn());
vi.mock("@/lib/v1.server", () => ({ v1Caller: caller }));
import { proposeAdd } from "@/lib/raise.server";
import {
  addInput,
  addText,
  raiseSettingsInput,
  suggestedPay,
  suggestedReason,
  summarize,
  type Suggestion,
} from "@/lib/raise-suggest";

const id = "7eb9b03f-9faa-44b3-ad41-de6d5eb3d640";
const s: Suggestion = {
  level: "excellent",
  months_used: 2,
  hourly_add: 3000,
  base_pct: 12,
  missing: [],
  last_raise: null,
  since: "2027-01-01",
  pay_kind: "hourly",
  months: [
    { month: "2027-04", done: false, kpi: 50, hours: 10, violations: 3 },
    { month: "2027-03", done: true, kpi: 99, hours: 120, violations: 0 },
    { month: "2027-02", done: true, kpi: 98.5, hours: 110, violations: 0 },
    { month: "2027-01", done: true, kpi: null, hours: 80, violations: 1 },
    { month: "2026-12", done: true, kpi: 70, hours: 80, violations: 2 },
  ],
};

describe("raise suggestion (display side)", () => {
  it("leaves out the running month, months before the last raise and months without a score", () => {
    expect(summarize(s, 6)).toEqual({
      months: 3,
      scored: 2,
      avg: 98.8,
      low: 98.5,
      hours: 103.3,
      violations: 1,
      late: 0,
    });
    expect(summarize(s, 2)).toMatchObject({ months: 2, violations: 0 });
    expect(summarize({ ...s, since: "2027-04-02" }, 4)).toMatchObject({ months: 0, avg: null });
  });
  it("pre-fills hourly pay in đồng and monthly pay in percent", () => {
    expect(suggestedPay(s, 25000, null)).toEqual({ hourly: 28000, base: null });
    expect(suggestedPay({ ...s, pay_kind: "monthly" }, null, 6_543_000)).toEqual({
      hourly: null,
      base: 7_328_000,
    });
    expect(suggestedPay({ ...s, level: "none" }, 25000, null)).toEqual({
      hourly: null,
      base: null,
    });
    expect(addText(s)).toBe("+3.000đ/giờ");
    expect(suggestedReason(s)).toContain("Xuất sắc: 2 tháng gần nhất điểm trung bình 98,8");
  });
  it("an increase is đồng per hour or percent, never both or neither", () => {
    const b = { employee_id: id, id: null, reason: "x" };
    expect(addInput.safeParse({ ...b, hourly_add: 1000, base_pct: null }).success).toBe(true);
    expect(addInput.safeParse({ ...b, hourly_add: null, base_pct: null }).success).toBe(false);
    expect(addInput.safeParse({ ...b, hourly_add: 1000, base_pct: 4 }).success).toBe(false);
  });
  it("settings refuse blanks and out-of-range numbers", () => {
    const l = { months: 2, avg_min: 98, month_min: 98, max_violations: 0, hourly_add: 3000 };
    const make = (over: object) => ({
      full_time_hours: 200,
      part_time_hours: 100,
      levels: (["excellent", "very_good", "good"] as const).map((key) => ({
        key,
        ...l,
        base_pct: 12,
        ...over,
      })),
    });
    expect(raiseSettingsInput.safeParse(make({})).success).toBe(true);
    expect(raiseSettingsInput.safeParse(make({ max_violations: null })).success).toBe(true);
    expect(raiseSettingsInput.safeParse(make({ max_late: 2, max_self: null })).success).toBe(true);
    expect(raiseSettingsInput.safeParse(make({ max_late: -1 })).success).toBe(false);
    expect(raiseSettingsInput.safeParse(make({ months: 7 })).success).toBe(false);
    expect(raiseSettingsInput.parse({ ...make({}), no_show_months: 3 }).no_show_months).toBe(3);
    expect(raiseSettingsInput.safeParse({ ...make({}), no_show_months: 13 }).success).toBe(false);
    expect(raiseSettingsInput.parse({ ...make({}), gap_months: 4 }).gap_months).toBe(4);
    expect(raiseSettingsInput.safeParse({ ...make({}), gap_months: 13 }).success).toBe(false);
    expect(raiseSettingsInput.safeParse(make({ avg_min: NaN })).success).toBe(false);
  });
});

describe("propose without seeing the pay", () => {
  let args: unknown;
  beforeEach(() => {
    caller.mockResolvedValue({
      supabase: {
        rpc: async (name: string, a?: unknown) => {
          if (name === "brewsip_raise_contract") return { data: 6, error: null };
          args = a;
          return { data: id, error: null };
        },
      },
    });
  });
  it("sends only the increase; the database works out the new pay", async () => {
    await proposeAdd({ employee_id: id, id: null, hourly_add: 3000, base_pct: null, reason: "x" });
    expect(args).toEqual({
      _employee: id,
      _id: null,
      _hourly_add: 3000,
      _base_pct: null,
      _reason: "x",
    });
  });
});
