import { describe, expect, it } from "vitest";
import { employeeScore, SCORE_RULES } from "@/lib/performance";

const m = (points: number, items: number) => ({
  points,
  checklist_completed_contributions: items,
});

describe("employeeScore", () => {
  it("starts at 100 with nothing in the period", () => {
    expect(employeeScore(m(0, 0)).total).toBe(100);
  });
  it("subtracts approved violation points and adds checklist items", () => {
    expect(employeeScore(m(50, 12))).toEqual({
      base: 100,
      checklist: 12,
      violations: 50,
      total: 62,
    });
  });
  it("caps the checklist bonus per period", () => {
    expect(employeeScore(m(0, 300)).total).toBe(100 + SCORE_RULES.checklistBonusCap);
  });
  it("never goes below the minimum", () => {
    expect(employeeScore(m(250, 5)).total).toBe(0);
  });
  it("supports no cap", () => {
    expect(employeeScore(m(0, 300), { ...SCORE_RULES, checklistBonusCap: null }).total).toBe(400);
  });
});
