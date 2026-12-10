import { describe, expect, it } from "vitest";
import {
  can,
  hasOperationalAccess,
  employeeInput,
  isStagingTarget,
  STAGING_URL,
  type Access,
  type Role,
} from "@/lib/access";
const base: Access = {
  userId: "a",
  active: true,
  owner: false,
  stores: [
    { id: "s1", store_name: "A", is_active: true },
    { id: "s2", store_name: "B", is_active: true },
  ],
  storeRoles: [],
};
const role = (r: Exclude<Role, "owner">): Access => ({
  ...base,
  storeRoles: [{ store_id: "s1", role: r, can_view_compensation: false }],
});
describe("V1 store access", () => {
  it("Owner has global operational control", () =>
    expect(can({ ...base, owner: true }, "access.manage")).toBe(true));
  it("inactive Owner has no access with a valid identity", () =>
    expect(can({ ...base, owner: true, active: false }, "access.manage")).toBe(false));
  it("role-less user has no operational access", () =>
    expect(hasOperationalAccess(base)).toBe(false));
  it("Manager cannot act at another store", () =>
    expect(can(role("manager"), "employees.manage", "s2")).toBe(false));
  it("Manager can manage assigned employees but never roles", () => {
    expect(can(role("manager"), "employees.manage", "s1")).toBe(true);
    expect(can(role("manager"), "access.manage", "s1")).toBe(false);
  });
  it("Partner reads employees but cannot write", () => {
    expect(can(role("partner"), "employees.read", "s1")).toBe(true);
    expect(can(role("partner"), "employees.manage", "s1")).toBe(false);
  });
  it("Shift leader sees operational colleagues, not personal records", () => {
    expect(can(role("shift_leader"), "colleagues.read", "s1")).toBe(true);
    expect(can(role("shift_leader"), "employees.read", "s1")).toBe(false);
  });
  it("Staff participates in shared checklists but never reports/approves violations", () => {
    expect(can(role("staff"), "checklist.perform", "s1")).toBe(true);
    expect(can(role("staff"), "violations.approve", "s1")).toBe(false);
    expect(can(role("staff"), "violations.report", "s1")).toBe(false);
  });
  it("same user may have different roles in different stores", () => {
    const a = {
      ...role("manager"),
      storeRoles: [
        ...role("manager").storeRoles,
        { store_id: "s2", role: "staff" as const, can_view_compensation: false },
      ],
    };
    expect(can(a, "employees.manage", "s1")).toBe(true);
    expect(can(a, "employees.manage", "s2")).toBe(false);
  });
  it("compensation requires scoped Manager flag; Staff never sees own salary", () => {
    expect(can(role("manager"), "compensation.read", "s1")).toBe(false);
    const a = role("manager");
    a.storeRoles[0]!.can_view_compensation = true;
    expect(can(a, "compensation.read", "s1")).toBe(true);
    expect(can(a, "compensation.read", "s2")).toBe(false);
    expect(can(role("staff"), "compensation.read", "s1")).toBe(false);
  });
  it("inactive store blocks store roles", () =>
    expect(can({ ...role("manager"), stores: [] }, "employees.manage", "s1")).toBe(false));
});
describe("safe V1 environment and staff input", () => {
  it("fails closed without Staging config or with Production", () => {
    expect(isStagingTarget(undefined, undefined)).toBe(false);
    expect(isStagingTarget("https://aisvhznkfeyvwtzeekzp.supabase.co", "public")).toBe(false);
    expect(isStagingTarget(STAGING_URL, "sb_secret_test")).toBe(false);
    expect(isStagingTarget(STAGING_URL, "sb_publishable_test")).toBe(true);
  });
  it("accepts an employee profile without a login account", () =>
    expect(
      employeeInput.safeParse({
        employee_code: "",
        full_name: "A",
        phone: "0900000000",
        position: "Barista",
        employment_type: "part_time",
        store_id: "67b75b42-99e8-40f2-91f2-22dca56a7e19",
        start_date: "",
        status: "resigned",
      }).success,
    ).toBe(true));
  it("requires a phone number and a position", () => {
    const base = {
      employee_code: "",
      full_name: "A",
      phone: "0900000000",
      position: "Barista",
      employment_type: "part_time",
      store_id: "67b75b42-99e8-40f2-91f2-22dca56a7e19",
      start_date: "",
      status: "active",
    };
    expect(employeeInput.safeParse({ ...base, phone: "" }).success).toBe(false);
    expect(employeeInput.safeParse({ ...base, phone: "abc123456" }).success).toBe(false);
    expect(employeeInput.safeParse({ ...base, position: "" }).success).toBe(false);
    expect(employeeInput.safeParse({ ...base, date_of_birth: "2000-01-31" }).success).toBe(true);
  });
  it("rejects fake store slugs and blank names", () =>
    expect(
      employeeInput.safeParse({ employee_code: "", full_name: "", store_id: "thai-phien" }).success,
    ).toBe(false));
});
