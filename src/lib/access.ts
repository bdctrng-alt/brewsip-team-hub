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
export const POSITIONS = ["Barista", "Phục vụ", "Thu ngân", "Trưởng ca", "Quản lý cửa hàng"];
const optionalDate = z.union([z.iso.date(), z.literal("")]);
export const employeeInput = z.object({
  id: z.uuid().optional(),
  // Blank on create: the database assigns the next NV0001-style code.
  employee_code: z.string().trim().max(50),
  full_name: z.string().trim().min(1).max(200),
  phone: z
    .string()
    .trim()
    .regex(/^\+?[0-9 .-]{9,20}$/, "Số điện thoại không hợp lệ."),
  position: z.string().trim().min(1).max(100),
  employment_type: z.enum(["part_time", "full_time"]),
  store_id: z.uuid(),
  start_date: optionalDate,
  date_of_birth: optionalDate.optional(),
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
  return (
    url === STAGING_URL &&
    projectRef(url) === STAGING_REF &&
    projectRef(url) !== PRODUCTION_REF &&
    !!key?.startsWith("sb_publishable_")
  );
}
export const STAGING_REF = "tosgmbcoylnkkktkqtwp";
export const PRODUCTION_REF = "aisvhznkfeyvwtzeekzp";
/** Extracts the project ref only from a canonical https://<ref>.supabase.co URL. */
export function projectRef(url: string | undefined) {
  return /^https:\/\/([a-z0-9]{20})\.supabase\.co$/.exec(url ?? "")?.[1] ?? null;
}
/** Reads the (not yet verified) issuer of a JWT. Only used to route; the issuing project verifies it. */
export function tokenIssuer(token: string) {
  try {
    const part = token.split(".")[1] ?? "";
    const json = JSON.parse(atob(part.replace(/-/g, "+").replace(/_/g, "/"))) as { iss?: unknown };
    return typeof json.iss === "string" ? json.iss : null;
  } catch {
    return null;
  }
}
/** The access token must be issued by the Staging Auth server, never Production. */
export function tokenIssuedByStaging(token: string) {
  return tokenIssuer(token) === `${STAGING_URL}/auth/v1`;
}
/** Production project (live app). The publishable key is public and also in the generated client. */
export const PRODUCTION_URL = `https://${PRODUCTION_REF}.supabase.co`;
export const PRODUCTION_PUBLISHABLE_KEY = "sb_publishable_eKnO_sMdJfjIXlUNeUwsjA_rlqJnGaO";
export type V1Target = { name: "staging" | "production"; url: string; key: string };
/**
 * Picks the database from the session's issuer, so a session is only ever sent back to the
 * project that issued it (Staging token → Staging, Production token → Production). The chosen
 * project then verifies the token with getUser. Staging also requires its server config.
 */
export function resolveTarget(
  token: string,
  staging: { url: string | undefined; key: string | undefined },
): V1Target | null {
  const iss = tokenIssuer(token);
  if (iss === `${STAGING_URL}/auth/v1`)
    return isStagingTarget(staging.url, staging.key)
      ? { name: "staging", url: STAGING_URL, key: staging.key! }
      : null;
  if (iss === `${PRODUCTION_URL}/auth/v1`)
    return { name: "production", url: PRODUCTION_URL, key: PRODUCTION_PUBLISHABLE_KEY };
  return null;
}
