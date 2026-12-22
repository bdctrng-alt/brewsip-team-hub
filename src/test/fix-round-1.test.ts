import { describe, expect, it } from "vitest";
import { can, type Access, type StoreRole } from "@/lib/access";
import { canOpenPage } from "@/lib/nav";
import { resolveStore } from "@/components/StoreContext";
import { decidedLine, splitEditable, targetInput } from "@/lib/revenue";
import { compensationInput, resubmitInput } from "@/lib/raise";

const base: Access = {
  userId: "me",
  active: true,
  owner: false,
  stores: [
    { id: "s1", store_name: "A", is_active: true },
    { id: "s2", store_name: "B", is_active: true },
  ],
  storeRoles: [],
};
const as = (role: StoreRole["role"], extra: Partial<StoreRole> = {}): Access => ({
  ...base,
  stores: [base.stores[0]!],
  storeRoles: [{ store_id: "s1", role, can_view_compensation: false, ...extra }],
});

describe("fix round 1 (Owner spec 2026-12-11)", () => {
  it("L6: menu and direct URLs follow the role", () => {
    for (const r of ["staff", "shift_leader"] as const) {
      expect(canOpenPage(as(r), "/cai-dat")).toBe(false);
      // Owner 2026-12-22: a Trưởng ca may propose raises, so the page opens for them.
      expect(canOpenPage(as(r), "/xet-tang-luong")).toBe(r === "shift_leader");
      expect(canOpenPage(as(r), "/kpi-thuong")).toBe(true);
    }
    for (const r of ["manager", "operating_partner", "partner"] as const) {
      expect(canOpenPage(as(r), "/xet-tang-luong")).toBe(true);
      expect(canOpenPage(as(r), "/cai-dat")).toBe(false);
    }
    expect(canOpenPage({ ...base, owner: true }, "/cai-dat")).toBe(true);
    expect(canOpenPage({ ...as("manager"), active: false }, "/")).toBe(false);
  });
  it("L5: a saved store is used only if the caller may access it", () => {
    expect(resolveStore(as("staff"), "s1")).toBe("s1");
    expect(resolveStore(as("staff"), "s2")).toBe("s1");
    expect(resolveStore(as("staff"), "all")).toBe("s1");
    expect(resolveStore({ ...base, owner: true }, "all")).toBe("all");
    expect(resolveStore({ ...base, owner: true }, "s2")).toBe("s2");
  });
  it("N4: only Trưởng ca and above close a shift run", () => {
    expect(can(as("staff"), "checklist.close", "s1")).toBe(false);
    for (const r of ["shift_leader", "manager", "operating_partner"] as const)
      expect(can(as(r), "checklist.close", "s1")).toBe(true);
    expect(can(as("shift_leader"), "checklist.close", "s2")).toBe(false);
  });
  it("L1: a Partner decides raises and edits pay; Manager and OP do not", () => {
    expect(can(as("partner"), "raises.decide", "s1")).toBe(true);
    expect(can(as("partner"), "compensation.manage", "s1")).toBe(true);
    for (const r of ["manager", "operating_partner", "shift_leader", "staff"] as const) {
      expect(can(as(r, { can_approve: true }), "raises.decide", "s1")).toBe(false);
      expect(can(as(r, { can_view_compensation: true }), "compensation.manage", "s1")).toBe(false);
    }
  });
  it("L4: the decision line names the real approver and capacity", () => {
    const at = "2026-12-11T05:00:00Z";
    expect(decidedLine("approved", "QA OP", "operating_partner", at)).toMatch(
      /^Đã duyệt bởi QA OP \(Operating Partner, được Owner ủy quyền\)/,
    );
    expect(decidedLine("approved", "Chủ thương hiệu", "owner", at)).toContain("(Owner)");
    expect(decidedLine("changes_requested", "X", "partner", at)).toMatch(/^Yêu cầu sửa lại/);
    expect(decidedLine("approved", "X", "owner", null)).toBe("");
  });
  it("N2: returned splits can be edited again; submitted/approved cannot", () => {
    for (const s of ["none", "draft", "rejected", "changes_requested"] as const)
      expect(splitEditable(s)).toBe(true);
    for (const s of ["submitted", "approved"] as const) expect(splitEditable(s)).toBe(false);
    const t = { store: "6f1f0c5e-3f7a-4a51-9a51-9c6f9d1d2b11", month: "2026-12", target: 1 };
    const tiers = [{ percent: 100, pool: 1 }];
    expect(targetInput.parse({ ...t, tiers }).submit).toBe(true);
    expect(targetInput.parse({ ...t, tiers, submit: false }).submit).toBe(false);
  });
  it("N1/N2 inputs need an amount; resubmission needs a reason", () => {
    const id = "6f1f0c5e-3f7a-4a51-9a51-9c6f9d1d2b11";
    expect(
      compensationInput.safeParse({
        employee_id: id,
        base_salary: null,
        hourly_rate: null,
        effective_date: "",
        note: "",
      }).success,
    ).toBe(false);
    expect(
      compensationInput.safeParse({
        employee_id: id,
        base_salary: 5_000_000,
        hourly_rate: null,
        effective_date: "2026-12-11",
        note: "",
      }).success,
    ).toBe(true);
    expect(
      resubmitInput.safeParse({
        id,
        proposed_base_salary: 1,
        proposed_hourly_rate: null,
        reason: " ",
      }).success,
    ).toBe(false);
  });
});
