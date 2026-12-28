import { describe, expect, it } from "vitest";
import {
  attendance,
  checklistScore,
  DEFAULT_CONFIG,
  kpiCoef,
  kpiScore,
  shiftBonus,
  splitFund,
  type ShareInput,
} from "@/lib/bonus";

// 11 staff, 807,75 h in total: Khải 210,25 h (coefficient 0,5, the scale of 2026), Uyên 80 h (KPI 100 → 1,0),
// the other 9 share the remaining 517,5 h.
const others = [60, 55.5, 58, 62.25, 50, 57.75, 59, 56, 59].map((h, i) => ({
  employee_id: `o${i}`,
  hours: h,
  coef: 0.85,
  eligible: true,
}));
const team = (over: Partial<ShareInput> = {}): ShareInput[] => [
  { employee_id: "khai", hours: 210.25, coef: 0.5, eligible: true },
  { employee_id: "uyen", hours: 80, coef: kpiCoef(100), eligible: true },
  ...others.map((o) => ({ ...o, ...over })),
];
const amount = (r: ReturnType<typeof splitFund>, id: string) =>
  r.shares.find((s) => s.employee_id === id)!.amount;

describe("Owner's worked example", () => {
  it("the team adds up to 807,75 h", () => {
    expect(team().reduce((s, r) => s + r.hours, 0)).toBe(807.75);
  });
  it("coefficients from 01/2027: 65 → 0,35 and 100 → 1,0", () => {
    expect(kpiCoef(65)).toBe(0.35);
    expect(kpiCoef(100)).toBe(1);
  });
  it("performance fund 1.000.000 đ: Khải 130.145 đ, Uyên 99.041 đ", () => {
    const r = splitFund(1_000_000, team());
    expect(amount(r, "khai")).toBe(130_145);
    expect(amount(r, "uyen")).toBe(99_041);
  });
  it("revenue fund 2.000.000 đ: Khải 260.291 đ, Uyên 198.081 đ", () => {
    const r = splitFund(2_000_000, team());
    expect(amount(r, "khai")).toBe(260_291);
    expect(amount(r, "uyen")).toBe(198_081);
  });
});

describe("Owner's extra cases", () => {
  it("1. only one eligible person gets their hours share, not the whole fund", () => {
    const r = splitFund(
      1_000_000,
      team({ eligible: false }).map((x) =>
        x.employee_id === "uyen" ? x : { ...x, eligible: false },
      ),
    );
    expect(amount(r, "uyen")).toBe(99_041);
    expect(r.paid).toBe(99_041);
    expect(r.kept).toBe(900_959);
  });
  it("2. all 11 at coefficient 1,0: the fund is paid out exactly", () => {
    for (const fund of [1_000_000, 2_000_000, 999_999]) {
      const r = splitFund(
        fund,
        team({ coef: 1 }).map((x) => ({ ...x, coef: 1 })),
      );
      expect(r.paid).toBe(fund);
      expect(r.kept).toBe(0);
    }
  });
  it("3. a coefficient of 0 pays 0 and the rest is not shared out again", () => {
    const rows = team().map((x) => (x.employee_id === "khai" ? { ...x, coef: kpiCoef(40) } : x));
    const r = splitFund(1_000_000, rows);
    expect(amount(r, "khai")).toBe(0);
    expect(amount(r, "uyen")).toBe(99_041); // unchanged
    expect(r.kept).toBeGreaterThan(260_000);
  });
  it("4. nobody eligible: nothing paid, the fund is kept", () => {
    const r = splitFund(
      1_000_000,
      team().map((x) => ({ ...x, eligible: false })),
    );
    expect(r.paid).toBe(0);
    expect(r.kept).toBe(1_000_000);
  });
  it("5. revenue target missed: revenue fund is 0 but performance bonus still paid", () => {
    expect(splitFund(0, team()).paid).toBe(0);
    expect(amount(splitFund(1_000_000, team()), "khai")).toBe(130_145);
  });
  it("6. part-timer with 95 h: no attendance bonus, still in the performance split", () => {
    const att = attendance({
      kind: "part_time",
      hours: 95,
      late_count: 0,
      unexcused_absences: 0,
      abandoned_shifts: 0,
    });
    expect(att.eligible).toBe(false);
    const r = splitFund(1_000_000, [
      { employee_id: "pt", hours: 95, coef: 1, eligible: true },
      { employee_id: "ft", hours: 200, coef: 1, eligible: true },
    ]);
    expect(amount(r, "pt")).toBe(322_034);
  });
  it("7. 200 h but often late: hours alone don't earn the attendance bonus", () => {
    const base = {
      kind: "full_time" as const,
      hours: 200,
      unexcused_absences: 0,
      abandoned_shifts: 0,
    };
    expect(attendance({ ...base, late_count: 0 }).coef).toBe(1);
    expect(attendance({ ...base, late_count: 3 }).coef).toBe(0.7);
    expect(attendance({ ...base, late_count: 10 }).eligible).toBe(false);
    expect(attendance({ ...base, late_count: 0, abandoned_shifts: 1 }).eligible).toBe(false);
    // Attendance fund 1.000.000 đ split by hours × attendance coefficient, never above the fund.
    const rows = [
      { id: "a", late: 0, h: 200 },
      { id: "b", late: 3, h: 200 },
      { id: "c", late: 0, h: 95, kind: "part_time" as const },
    ].map((x) => {
      const att = attendance({
        ...base,
        kind: x.kind ?? "full_time",
        hours: x.h,
        late_count: x.late,
      });
      return { employee_id: x.id, hours: x.h, coef: att.coef, eligible: att.eligible };
    });
    // Old separate attendance fund (before SQL 85 it was 1.000.000 đ; the default is now 0).
    const r = splitFund(1_000_000, rows);
    expect(r.shares.map((s) => s.amount)).toEqual([404_040, 282_828, 0]);
    expect(r.kept).toBe(1_000_000 - 404_040 - 282_828);
  });
});

describe("shift revenue bonus", () => {
  const people = [
    { employee_id: "a", checklist_done: true, violated: false, eligible: true },
    { employee_id: "b", checklist_done: false, violated: false, eligible: true },
    { employee_id: "c", checklist_done: true, violated: true, eligible: true },
  ];
  it("4tr per shift, 2tr for the evening shift; each person judged alone", () => {
    expect(shiftBonus("Ca sáng", 3_999_999, people).reached).toBe(false);
    const day = shiftBonus("Ca sáng", 4_000_000, people);
    expect(day.awards.map((a) => a.amount)).toEqual([50_000, 0, 0]);
    expect(shiftBonus("Ca tối", 2_000_000, people).awards[0]?.amount).toBe(50_000);
    expect(shiftBonus("Ca tối", null, people).awards[0]?.amount).toBe(0);
  });
});

describe("coefficient 1,1", () => {
  const p = (employee_id: string, coef: number) => ({
    employee_id,
    hours: 100,
    coef,
    eligible: true,
  });
  it("is paid from money left over: nobody else gets less", () => {
    const r = splitFund(1_000_000, [p("a", 1.1), p("b", 0.5)]);
    expect(r.shares.map((s) => s.amount)).toEqual([550_000, 250_000]);
  });
  it("shares the whole fund in proportion when nothing is left over", () => {
    const r = splitFund(1_000_000, [p("a", 1.1), p("b", 1)]);
    expect(r.shares.map((s) => s.amount)).toEqual([523_810, 476_190]);
    expect(r.paid).toBe(1_000_000);
  });
});

describe("rounding and budget", () => {
  it("never pays more than the fund, whatever the hours", () => {
    let seed = 7;
    const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
    for (let n = 0; n < 300; n++) {
      const rows = Array.from({ length: 1 + Math.floor(rnd() * 20) }, (_, i) => ({
        employee_id: String(i),
        hours: Math.round(rnd() * 25000) / 100,
        coef: rnd() < 0.3 ? 1 : ([0, 0.5, 0.7, 0.85, 0.95, 1.1][Math.floor(rnd() * 6)] ?? 0),
        eligible: rnd() > 0.1,
      }));
      const fund = Math.floor(rnd() * 3_000_000);
      const r = splitFund(fund, rows);
      expect(r.paid).toBeLessThanOrEqual(fund);
      for (const s of r.shares) {
        expect(Number.isInteger(s.amount)).toBe(true);
        expect(Math.abs(s.amount - s.exact)).toBeLessThan(1);
      }
    }
  });
});

describe("checklist and KPI score", () => {
  it("weights count; exempt is left out; failed and missed are not done", () => {
    const r = checklistScore([
      { weight: 3, result: "done" },
      { weight: 2, result: "done" },
      { weight: 1, result: "failed" },
      { weight: 2, result: "missed" },
      { weight: 3, result: "exempt" },
    ]);
    expect(r).toEqual({ assigned: 8, done: 5, score: 62.5 });
  });
  it("nothing assigned gives no score", () => {
    expect(checklistScore([{ weight: 2, result: "exempt" }]).score).toBeNull();
  });
  it("KPI = max(0, checklist − violation points) and the scale bands", () => {
    expect(kpiScore(92, 5)).toBe(87);
    expect(kpiScore(40, 50)).toBe(0);
    expect(kpiScore(100, 0, 8)).toBe(108);
    expect(kpiScore(40, 50, 5)).toBe(0);
    expect([110, 105, 104.9].map((s) => kpiCoef(s))).toEqual([1.1, 1.1, 1]);
    expect([100, 95, 94.6, 90, 89, 80, 79, 70, 69, 60, 59.9, 0].map((s) => kpiCoef(s))).toEqual([
      1, 1, 0.95, 0.95, 0.75, 0.75, 0.55, 0.55, 0.35, 0.35, 0, 0,
    ]);
  });
});

describe("one fund for hiệu suất + chuyên cần (Owner 2026-12-28, SQL 85)", () => {
  it("has no separate attendance fund any more", () => {
    expect(DEFAULT_CONFIG.attendance_fund).toBe(0);
    expect(DEFAULT_CONFIG.performance_fund).toBe(1_000_000);
    expect(DEFAULT_CONFIG.revenue_fund).toBe(2_000_000);
  });
  it("splits by hours × coefficient; a no-show keeps nothing and the money stays in the fund", () => {
    // 3 people × 200 h and 4 × 100 h, all at 1,0; the last one skipped a shift.
    const rows = [
      ...["a1", "a2", "a3"].map((id) => ({ employee_id: id, hours: 200, coef: 1, eligible: true })),
      ...["b1", "b2", "b3"].map((id) => ({ employee_id: id, hours: 100, coef: 1, eligible: true })),
      { employee_id: "b4", hours: 100, coef: 1, eligible: false },
    ];
    const perf = splitFund(DEFAULT_CONFIG.performance_fund, rows);
    expect(perf.shares.map((x) => x.amount)).toEqual([
      200_000, 200_000, 200_000, 100_000, 100_000, 100_000, 0,
    ]);
    expect(perf.kept).toBe(100_000);
    const rev = splitFund(
      DEFAULT_CONFIG.revenue_fund,
      rows.map((r) => ({ ...r, eligible: true })),
    );
    expect(rev.shares[0]?.amount).toBe(400_000);
    expect(rev.shares[3]?.amount).toBe(200_000);
    expect(rev.paid).toBe(2_000_000);
  });
});
