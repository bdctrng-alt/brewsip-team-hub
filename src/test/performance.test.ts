import { describe, it, expect } from "vitest";
import {
  canManageRule,
  canReadTeam,
  officialPoints,
  percentage,
  monthRange,
  reviewInput,
  metricFilter,
} from "@/lib/performance";
import { can, type Access } from "@/lib/access";
const store = "67b75b42-99e8-40f2-91f2-22dca56a7e19";
function access(role: "manager" | "shift_leader" | "partner" | "staff", active = true): Access {
  return {
    userId: store,
    active,
    owner: false,
    stores: [{ id: store, is_active: true, store_name: "Test" }],
    storeRoles: [{ store_id: store, role, can_view_compensation: false }],
  };
}
describe("V1 performance rules", () => {
  it("only approved snapshot points count", () =>
    expect(
      officialPoints([
        { status: "pending", rule_snapshot: { point_deduction: 100 } },
        { status: "approved", rule_snapshot: { point_deduction: 5 } },
        { status: "rejected", rule_snapshot: { point_deduction: 90 } },
      ]),
    ).toBe(5));
  it("editing current rule cannot change recorded snapshot points", () => {
    const rule = { point_deduction: 5 };
    const recorded = { status: "approved", rule_snapshot: { ...rule } };
    rule.point_deduction = 99;
    expect(officialPoints([recorded])).toBe(5);
  });
  it("zero assignments is not a fake completion percentage", () =>
    expect(percentage(0, 0)).toBeNull());
  it("completion ratios remain separate", () => expect(percentage(3, 4)).toBe(75));
  it("manager manages only store-owned rules in assigned store", () => {
    expect(canManageRule(access("manager"), store)).toBe(true);
    expect(canManageRule(access("manager"), null)).toBe(false);
    expect(canManageRule(access("manager"), "other")).toBe(false);
  });
  it.each(["staff", "partner", "shift_leader"] as const)("%s cannot manage violation rules", (r) =>
    expect(canManageRule(access(r), store)).toBe(false),
  );
  it("only active owner manages chain rules", () => {
    expect(canManageRule({ ...access("staff"), owner: true }, null)).toBe(true);
    expect(canManageRule({ ...access("staff", false), owner: true }, null)).toBe(false);
  });
  it("shift leaders can report but never approve, including own record", () => {
    expect(can(access("shift_leader"), "violations.report", store)).toBe(true);
    expect(can(access("shift_leader"), "violations.approve", store)).toBe(false);
  });
  it("staff cannot read team metrics", () =>
    expect(canReadTeam(access("staff"), store)).toBe(false));
  it("manager and partner can follow assigned team only", () => {
    expect(canReadTeam(access("manager"), store)).toBe(true);
    expect(canReadTeam(access("partner"), store)).toBe(true);
    expect(canReadTeam(access("manager"), "other")).toBe(false);
  });
  it("monthly correction requires reason", () =>
    expect(
      reviewInput.safeParse({
        employee_id: store,
        month: "2026-12",
        note: "Test",
        supersedes: store,
        correction_reason: "",
      }).success,
    ).toBe(false));
  it("date range cannot reverse or exceed 366 days", () => {
    expect(metricFilter.safeParse({ from: "2026-12-10", to: "2026-12-01", page: 1 }).success).toBe(
      false,
    );
    expect(metricFilter.safeParse({ from: "2024-01-01", to: "2026-12-01", page: 1 }).success).toBe(
      false,
    );
  });
  it("month includes leap-year last day", () =>
    expect(monthRange("2024-02")).toEqual({ from: "2024-02-01", to: "2024-02-29" }));
});
