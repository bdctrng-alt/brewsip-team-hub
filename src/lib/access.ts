import { z } from "zod";

export const roleSchema = z.enum(["owner", "partner", "manager", "shift_leader", "staff"]);
export type Role = z.infer<typeof roleSchema>;
export type StoreRole = {
  store_id: string;
  role: Exclude<Role, "owner">;
  can_view_compensation: boolean;
};
export type Access = {
  userId: string;
  active: boolean;
  owner: boolean;
  storeRoles: StoreRole[];
  stores: { id: string; store_name: string; is_active: boolean }[];
};
export type Permission =
  | "employees.read"
  | "employees.manage"
  | "colleagues.read"
  | "content.manage"
  | "checklist.perform"
  | "violations.report"
  | "violations.approve"
  | "access.manage"
  | "compensation.read";
const grants: Record<Permission, readonly Role[]> = {
  "employees.read": ["partner", "manager"],
  "employees.manage": ["manager"],
  "colleagues.read": ["partner", "manager", "shift_leader"],
  "content.manage": ["manager"],
  "checklist.perform": ["manager", "shift_leader", "staff"],
  "violations.report": ["manager", "shift_leader"],
  "violations.approve": ["manager"],
  "access.manage": [],
  "compensation.read": [],
};
export function can(access: Access | null, permission: Permission, storeId?: string): boolean {
  if (!access?.active) return false;
  if (access.owner) return true;
  if (!storeId || !access.stores.some((s) => s.id === storeId && s.is_active)) return false;
  return access.storeRoles.some(
    (r) =>
      r.store_id === storeId &&
      (permission === "compensation.read"
        ? r.role === "manager" && r.can_view_compensation
        : grants[permission].includes(r.role)),
  );
}
export function hasOperationalAccess(access: Access | null) {
  return (
    !!access?.active &&
    (access.owner ||
      access.storeRoles.some((r) => access.stores.some((s) => s.id === r.store_id && s.is_active)))
  );
}
export const employeeInput = z.object({
  id: z.uuid().optional(),
  employee_code: z.string().trim().min(1).max(50),
  full_name: z.string().trim().min(1).max(200),
  phone: z.string().trim().max(30),
  position: z.string().trim().max(100),
  employment_type: z.enum(["part_time", "full_time"]),
  store_id: z.uuid(),
  start_date: z.union([z.iso.date(), z.literal("")]),
  status: z.enum(["active", "inactive", "resigned"]),
});
export type EmployeeInput = z.infer<typeof employeeInput>;
export type Employee = EmployeeInput & {
  id: string;
  user_id: string | null;
  created_at: string;
  updated_at: string;
};
export const STAGING_URL = "https://tosgmbcoylnkkktkqtwp.supabase.co";
export function isStagingTarget(url: string | undefined, key: string | undefined) {
  return url === STAGING_URL && !!key?.startsWith("sb_publishable_");
}
