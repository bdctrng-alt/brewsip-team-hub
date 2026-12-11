import { describe, expect, it } from "vitest";
import { can, type Access, type StoreRole } from "@/lib/access";
import { approveFlagAllowed, compensationFlagAllowed, storeRoleInput } from "@/lib/admin";
import { canApproveMaterial } from "@/lib/operations";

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
const as = (r: Partial<StoreRole> & Pick<StoreRole, "role">): Access => ({
  ...base,
  storeRoles: [{ store_id: "s1", can_view_compensation: false, ...r }],
});
const op = as({ role: "operating_partner" });
const delegated = as({ role: "operating_partner", can_approve: true });

describe("six roles (Owner rules 2026-12-10)", () => {
  it("an Operating Partner runs the store like a Manager", () => {
    for (const p of ["employees.manage", "content.manage", "violations.report"] as const)
      expect(can(op, p, "s1")).toBe(true);
  });
  it("…but approves only where the Owner delegated", () => {
    expect(can(op, "content.approve", "s1")).toBe(false);
    expect(can(op, "violations.approve", "s1")).toBe(false);
    expect(can(delegated, "content.approve", "s1")).toBe(true);
    expect(can(delegated, "violations.approve", "s1")).toBe(true);
  });
  it("every role is limited to its assigned stores", () => {
    expect(can(delegated, "content.approve", "s2")).toBe(false);
    expect(can(op, "employees.manage", "s2")).toBe(false);
  });
  it("Managers write training but do not publish it", () => {
    const m = as({ role: "manager" });
    expect(can(m, "content.manage", "s1")).toBe(true);
    expect(can(m, "content.approve", "s1")).toBe(false);
  });
  it("a Partner only views and proposes", () => {
    const p = as({ role: "partner" });
    expect(can(p, "employees.read", "s1")).toBe(true);
    expect(can(p, "employees.manage", "s1")).toBe(false);
    expect(can(p, "content.manage", "s1")).toBe(false);
    expect(can(p, "raises.propose", "s1")).toBe(true);
  });
  it("salary: OP and Partner see their stores; a Manager needs the Owner's flag (2026-12-11)", () => {
    expect(can(op, "compensation.read", "s1")).toBe(true);
    expect(can(as({ role: "partner" }), "compensation.read", "s1")).toBe(true);
    expect(can(as({ role: "partner" }), "compensation.manage", "s1")).toBe(true);
    expect(can(op, "compensation.manage", "s1")).toBe(false);
    expect(can(as({ role: "manager" }), "compensation.read", "s1")).toBe(false);
    expect(
      can(as({ role: "manager", can_view_compensation: true }), "compensation.read", "s1"),
    ).toBe(true);
    expect(can(as({ role: "shift_leader" }), "compensation.read", "s1")).toBe(false);
    expect(can(as({ role: "partner" }), "compensation.read", "s2")).toBe(false);
  });
  it("nobody approves their own training material; the Owner always may", () => {
    const own = { store_id: "s1", created_by: "me", submitted_by: "me" };
    const other = { store_id: "s1", created_by: "x", submitted_by: "x" };
    expect(canApproveMaterial(delegated, other, "s1")).toBe(true);
    expect(canApproveMaterial(delegated, own, "s1")).toBe(false);
    expect(canApproveMaterial(delegated, null, "s1")).toBe(false);
    expect(canApproveMaterial(op, other, "s1")).toBe(false);
    expect(canApproveMaterial({ ...base, owner: true }, own, "s1")).toBe(true);
  });
  it("Settings only lets the Owner delegate approvals to an Operating Partner", () => {
    expect(approveFlagAllowed("operating_partner", true)).toBe(true);
    expect(approveFlagAllowed("manager", true)).toBe(false);
    expect(compensationFlagAllowed("operating_partner", true)).toBe(true);
    expect(compensationFlagAllowed("partner", true)).toBe(false);
    const parsed = storeRoleInput.parse({
      user_id: "6f1f0c5e-3f7a-4a51-9a51-9c6f9d1d2b11",
      store_id: "6f1f0c5e-3f7a-4a51-9a51-9c6f9d1d2b12",
      role: "operating_partner",
      can_view_compensation: false,
      reason: "Ủy quyền",
    });
    expect(parsed.can_approve).toBe(false);
  });
});
