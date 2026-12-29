import { z } from "zod";

export const roleSchema = z.enum([
  "owner",
  "operating_partner",
  "partner",
  "manager",
  "shift_leader",
  "staff",
]);
export type Role = z.infer<typeof roleSchema>;
export type StoreRole = {
  store_id: string;
  role: Exclude<Role, "owner">;
  can_view_compensation: boolean;
  /** Operating Partner only: the Owner delegated approvals at this store. */
  can_approve?: boolean;
};
export type Access = {
  userId: string;
  active: boolean;
  owner: boolean;
  storeRoles: StoreRole[];
  stores: { id: string; store_name: string; is_active: boolean }[];
  /** Stores where this person only does Kho hàng (SQL 100). Never in `stores`: no other page may use them. */
  stockStores?: { id: string; store_name: string; is_active: boolean }[];
};
export type Permission =
  | "employees.read"
  | "employees.manage"
  | "colleagues.read"
  | "content.manage"
  | "content.approve"
  | "checklist.perform"
  | "checklist.close"
  | "violations.report"
  | "violations.approve"
  | "raises.propose"
  | "raises.decide"
  | "access.manage"
  | "compensation.read"
  | "compensation.manage";
// An Operating Partner works like a store Manager; it approves only where the Owner delegated.
const grants: Record<Permission, readonly Role[]> = {
  "employees.read": ["operating_partner", "partner", "manager"],
  "employees.manage": ["operating_partner", "manager"],
  "colleagues.read": ["operating_partner", "partner", "manager", "shift_leader"],
  "content.manage": ["operating_partner", "manager"],
  "content.approve": [],
  "checklist.perform": ["operating_partner", "manager", "shift_leader", "staff"],
  // N4: staff tick items; only a Trưởng ca or above confirms and closes the shared shift run.
  "checklist.close": ["operating_partner", "manager", "shift_leader"],
  "violations.report": ["operating_partner", "manager", "shift_leader"],
  "violations.approve": ["manager"],
  "raises.propose": ["operating_partner", "partner", "manager"],
  // Owner decision 2026-12-11: a Partner approves raises and edits salaries in assigned stores.
  "raises.decide": ["partner"],
  "access.manage": [],
  // Operating Partner and Partner see salaries in their stores; a Manager only with the Owner's tick.
  "compensation.read": ["operating_partner", "partner"],
  "compensation.manage": ["partner"],
};
function granted(r: StoreRole, permission: Permission) {
  if (permission === "compensation.read" && r.role === "manager") return r.can_view_compensation;
  // Delegated approvals: training, violations, KPI target and bonus split.
  if (
    (permission === "content.approve" || permission === "violations.approve") &&
    r.role === "operating_partner"
  )
    return r.can_approve === true;
  return grants[permission].includes(r.role);
}
export function can(access: Access | null, permission: Permission, storeId?: string): boolean {
  if (!access?.active) return false;
  if (access.owner) return true;
  if (!storeId || !access.stores.some((s) => s.id === storeId && s.is_active)) return false;
  return access.storeRoles.some((r) => r.store_id === storeId && granted(r, permission));
}
export function hasOperationalAccess(access: Access | null) {
  return (
    !!access?.active &&
    (access.owner ||
      access.storeRoles.some((r) => access.stores.some((s) => s.id === r.store_id && s.is_active)))
  );
}
/** Nhân viên / Trưởng ca at every store they work at: they get the short home page and menu. */
export function isFrontline(access: Access | null) {
  if (!access?.active || access.owner) return false;
  const roles = access.storeRoles.filter((r) =>
    access.stores.some((s) => s.id === r.store_id && s.is_active),
  );
  return roles.length > 0 && roles.every((r) => r.role === "staff" || r.role === "shift_leader");
}
export const POSITIONS = [
  "Barista",
  "Phục vụ",
  "Thu ngân",
  "Trưởng ca",
  "Quản lý cửa hàng",
  "Partner",
  "Operating Partner",
];
/** Positions with no contract type: the "Loại hợp đồng" box is hidden for them. */
export const NO_CONTRACT_POSITIONS = ["Partner", "Operating Partner"];
export const needsContract = (position: string | null | undefined) =>
  !NO_CONTRACT_POSITIONS.includes((position ?? "").trim());
const optionalDate = z.union([z.iso.date(), z.literal("")]);
/** Same range as the database check on employees.date_of_birth (SQL 08). */
export const BIRTH_MIN = "1940-01-01";
export const BIRTH_MAX = "2015-12-31";
/** Catches typos such as year 0008 (Safari lets a 4-digit year start with zeros). */
export const START_MIN = "1990-01-01";
export const START_MAX = "2100-12-31";
const inRange = (min: string, max: string) => (v: string | undefined) =>
  !v || (v >= min && v <= max);
/** Phone and position matter only for people at work: "Tạm ngừng" and "Đã nghỉ việc" save without them. */
export const needsContact = (e: { id?: string | undefined; status: string }) =>
  !e.id || e.status === "active";
export const validPhone = (v: string) => /^\+?[0-9 .-]{9,20}$/.test(v.trim());
export const employeeInput = z
  .object({
    id: z.uuid().optional(),
    // Blank on create: the database assigns the next NV0001-style code.
    employee_code: z.string().trim().max(50),
    full_name: z.string().trim().min(1).max(200),
    phone: z.string().trim().max(50),
    position: z.string().trim().max(100),
    employment_type: z.enum(["part_time", "full_time"]),
    store_id: z.uuid(),
    start_date: optionalDate.refine(
      inRange(START_MIN, START_MAX),
      "Ngày bắt đầu làm không hợp lệ.",
    ),
    date_of_birth: optionalDate
      .optional()
      .refine(inRange(BIRTH_MIN, BIRTH_MAX), "Năm sinh phải từ 1940 đến 2015."),
    status: z.enum(["active", "inactive", "resigned"]),
  })
  .superRefine((e, ctx) => {
    if (!needsContact(e)) return;
    if (!validPhone(e.phone))
      ctx.addIssue({ code: "custom", path: ["phone"], message: "Số điện thoại không hợp lệ." });
    if (!e.position) ctx.addIssue({ code: "custom", path: ["position"], message: "Chọn vị trí." });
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
/** The person a token says it belongs to; only trusted once the Auth server has confirmed it. */
export function tokenSubject(token: string): string | null {
  const part = token.split(".")[1];
  if (!part) return null;
  try {
    const json = JSON.parse(atob(part.replace(/-/g, "+").replace(/_/g, "/"))) as { sub?: unknown };
    return typeof json.sub === "string" && /^[0-9a-f-]{36}$/i.test(json.sub) ? json.sub : null;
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
