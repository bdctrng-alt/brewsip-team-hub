import { z } from "zod";
import type { Role } from "./access";

export const ADMIN_CONTRACT = 4;
export const storeRoleSchema = z.enum([
  "operating_partner",
  "partner",
  "manager",
  "shift_leader",
  "staff",
]);
export type StoreRoleName = z.infer<typeof storeRoleSchema>;

export const storeInput = z.object({
  id: z.uuid().optional(),
  store_code: z
    .string()
    .trim()
    .toUpperCase()
    .regex(/^[A-Z0-9-]{2,20}$/, "Mã cửa hàng chỉ gồm chữ in hoa, số, gạch ngang (2–20 ký tự)."),
  store_name: z.string().trim().min(1).max(200),
  address: z.string().trim().max(300),
  is_active: z.boolean(),
  expected_updated_at: z.string().optional(),
});
export type StoreInput = z.infer<typeof storeInput>;

export const inviteInput = z.object({
  employee_id: z.uuid(),
  email: z.email().trim().toLowerCase(),
  role: storeRoleSchema,
});
export const linkInput = z.object({ employee_id: z.uuid(), user_id: z.uuid() });
export const invitationAction = z.object({ invitation_id: z.uuid() });
export const accountStatusInput = z.object({
  user_id: z.uuid(),
  active: z.boolean(),
  reason: z.string().trim().min(3).max(500),
});
export const storeRoleInput = z.object({
  user_id: z.uuid(),
  store_id: z.uuid(),
  role: storeRoleSchema.nullable(), // null revokes the store role
  can_view_compensation: z.boolean(),
  /** "Ủy quyền phê duyệt": Operating Partner only. */
  can_approve: z.boolean().default(false),
  reason: z.string().trim().min(3).max(500),
});
export const stockKeeperInput = z.object({
  user_id: z.uuid(),
  store_id: z.uuid(),
  on: z.boolean(),
});
export const ownerInput = z.object({
  user_id: z.uuid(),
  grant: z.boolean(),
  reason: z.string().trim().min(3).max(500),
});
export const scopeInput = z.object({
  material_id: z.uuid(),
  store_id: z.uuid(),
  applies: z.boolean(),
});

export type InvitationStatus = "pending" | "sent" | "link_failed" | "accepted" | "cancelled";
export type AdminStore = {
  id: string;
  store_code: string;
  store_name: string;
  address: string | null;
  is_active: boolean;
  updated_at: string;
  employee_count: number;
  managers: string[];
  partners: string[];
};
export type AdminAccount = {
  user_id: string | null;
  employee_id: string | null;
  full_name: string;
  email: string | null;
  employee_store_id: string | null;
  is_active: boolean | null;
  owner: boolean;
  roles: {
    store_id: string;
    role: StoreRoleName;
    can_view_compensation: boolean;
    can_approve?: boolean;
  }[];
  invitation: { id: string; status: InvitationStatus; sent_at: string | null } | null;
  /** Stores where this person only does Kho hàng (SQL 100). */
  stock_stores?: string[];
};
export type AuditRow = {
  id: string;
  action: string;
  table_name: string;
  record_id: string | null;
  actor_name: string | null;
  created_at: string;
  reason: string | null;
};

/** Distinguishes the two supported cases: profile without login vs. linked login. */
export function accountState(
  a: Pick<AdminAccount, "user_id" | "employee_id" | "invitation" | "is_active">,
) {
  if (a.invitation && ["pending", "sent", "link_failed"].includes(a.invitation.status))
    return a.invitation.status === "link_failed" ? "link_failed" : "invited";
  if (!a.user_id) return "no_account";
  if (!a.employee_id) return "unlinked_account";
  return a.is_active === false ? "locked" : "active";
}
export const ACCOUNT_STATE_LABEL: Record<ReturnType<typeof accountState>, string> = {
  no_account: "Chưa có tài khoản",
  invited: "Đã gửi lời mời",
  link_failed: "Mời xong, liên kết lỗi",
  unlinked_account: "Tài khoản chưa liên kết hồ sơ",
  locked: "Đã khóa",
  active: "Đang hoạt động",
};
/** Only open invitations can be resent or cancelled; accepted ones never. */
export function canResend(status: InvitationStatus) {
  return status === "sent" || status === "link_failed" || status === "pending";
}
export const canCancel = canResend;
/** Compensation visibility is a Manager / Operating Partner flag. */
export function compensationFlagAllowed(role: StoreRoleName | null, flag: boolean) {
  return !flag || role === "manager" || role === "operating_partner";
}
/** Approval delegation is only for an Operating Partner. */
export function approveFlagAllowed(role: StoreRoleName | null, flag: boolean) {
  return !flag || role === "operating_partner";
}
/** New assignments only target active stores; history stays readable. */
export function assignableStore(store: { is_active: boolean } | undefined) {
  return !!store?.is_active;
}
/** Callers may never change their own grants (prevents self-promotion). */
export function selfChange(callerId: string, targetId: string) {
  return callerId === targetId;
}
export function ownerRevocable(activeOwnerCount: number, targetIsActiveOwner: boolean) {
  return !targetIsActiveOwner || activeOwnerCount > 1;
}
export const ROLE_LABEL: Record<Role, string> = {
  owner: "Brand Owner",
  operating_partner: "Operating Partner",
  partner: "Business Partner",
  manager: "Store Manager",
  shift_leader: "Shift Leader",
  staff: "Staff",
};
