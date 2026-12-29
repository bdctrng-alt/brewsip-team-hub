import { z } from "zod";
import { can, type Access } from "./access";
import type { Suggestion } from "./raise-suggest";
import type { Trial } from "./trial";

// Xét tăng lương: a Manager / Partner / Operating Partner proposes; the Owner, or a Partner of the
// store (Owner decision 2026-12-11), approves. Nobody approves their own proposal except the Owner.
// Since 2026-12-22 the app also suggests who deserves a raise (raise-suggest.ts); people still decide.
const money = (max: number) => z.number().int().min(0).max(max).nullable();
export const proposeInput = z
  .object({
    employee_id: z.uuid(),
    proposed_base_salary: money(1_000_000_000),
    proposed_hourly_rate: money(10_000_000),
    reason: z.string().trim().min(1, "Cần lý do đề xuất").max(2000),
  })
  .refine(
    (v) => v.proposed_base_salary !== null || v.proposed_hourly_rate !== null,
    "Nhập lương theo giờ hoặc lương tháng đề xuất",
  );
export const decideInput = z
  .object({
    id: z.uuid(),
    action: z.enum(["approve", "reject", "request_changes"]),
    note: z.string().trim().max(2000),
    effective_date: z.union([z.iso.date(), z.literal("")]),
  })
  .refine(
    (v) => v.action === "approve" || v.note.length > 0,
    "Cần lý do khi từ chối hoặc yêu cầu chỉnh sửa",
  );
export const resubmitInput = z
  .object({
    id: z.uuid(),
    proposed_base_salary: money(1_000_000_000),
    proposed_hourly_rate: money(10_000_000),
    reason: z.string().trim().min(1, "Cần lý do đề xuất").max(2000),
  })
  .refine(
    (v) => v.proposed_base_salary !== null || v.proposed_hourly_rate !== null,
    "Nhập lương theo giờ hoặc lương tháng đề xuất",
  );
/** N1: enters / changes a salary; the database decides who may (a Quản lý only the first one). */
export const compensationInput = z
  .object({
    employee_id: z.uuid(),
    base_salary: money(1_000_000_000),
    hourly_rate: money(10_000_000),
    effective_date: z.union([z.iso.date(), z.literal("")]),
    note: z.string().trim().max(2000),
  })
  .refine(
    (v) => v.base_salary !== null || v.hourly_rate !== null,
    "Nhập lương theo giờ hoặc lương tháng",
  );
export type CompensationHistory = {
  id: string;
  old_base_salary: number | null;
  old_hourly_rate: number | null;
  base_salary: number | null;
  hourly_rate: number | null;
  effective_date: string;
  source: "initial" | "manual" | "raise" | "legacy";
  note: string | null;
  created_at: string;
  changed_by_name: string | null;
  changed_by_role: string | null;
};
export type Compensation = {
  can_edit: boolean;
  /** Quản lý: may enter the first salary, not change it afterwards. Absent before SQL 62. */
  first_only?: boolean;
  /** May not change this salary directly, but may propose a raise. Absent before SQL 62. */
  by_proposal?: boolean;
  current: { base_salary: number | null; hourly_rate: number | null; updated_at: string } | null;
  history: CompensationHistory[];
  /** Lương thử việc; both absent before SQL 104. */
  can_trial?: boolean;
  trial?: Trial | null;
} | null;
export const SOURCE_LABEL: Record<CompensationHistory["source"], string> = {
  initial: "Lương khởi điểm",
  manual: "Điều chỉnh",
  raise: "Duyệt tăng lương",
  legacy: "Mức có sẵn",
};
export const raiseFilter = z.object({
  store: z.uuid().optional(),
  status: z.enum(["pending", "approved", "rejected", "cancelled", "changes_requested"]).optional(),
  page: z.number().int().min(1).max(10000).default(1),
});
export type RaiseFacts = {
  start_date: string | null;
  months_worked: number | null;
  last_raise_date: string | null;
  training_assigned: number | null;
  training_completed: number | null;
  checklist_contributions_90d: number | null;
  latest_review: { month: string; note: string } | null;
  /** Snapshot on the day of the proposal (SQL 52). */
  suggestion?: Suggestion;
  /** Proposed as "tăng thêm" by someone who may not see the pay. */
  add?: { hourly: number | null; base_pct: number | null };
};
export type RaiseCandidate = {
  employee_id: string;
  full_name: string;
  employee_code: string;
  store_id: string;
  employment_type: "part_time" | "full_time";
  base_salary: number | null;
  hourly_rate: number | null;
  pay_visible: boolean;
  facts: RaiseFacts;
  pending_id: string | null;
};
export type RaiseProposal = {
  id: string;
  employee_id: string;
  employee_name: string;
  store_id: string;
  proposed_by: string;
  proposed_by_name?: string | null;
  current_base_salary: number | null;
  current_hourly_rate: number | null;
  proposed_base_salary: number | null;
  proposed_hourly_rate: number | null;
  /** false: the caller may not see this person's pay, amounts are hidden by the database. */
  pay_visible?: boolean;
  reason: string;
  facts: RaiseFacts;
  status: RaiseStatus;
  decided_by: string | null;
  decided_by_name?: string | null;
  decided_role?: string | null;
  /** The database's verdict: caller may approve this proposal now. */
  can_decide?: boolean;
  decided_at: string | null;
  decision_note: string | null;
  effective_date: string | null;
  created_at: string;
  total: number;
};
export type RaiseStatus = "pending" | "approved" | "rejected" | "cancelled" | "changes_requested";
export const RAISE_STATUS: Record<RaiseStatus, string> = {
  pending: "Chờ duyệt",
  changes_requested: "Cần sửa lại",
  approved: "Đã duyệt",
  rejected: "Từ chối",
  cancelled: "Đã hủy",
};
export const ROLE_LABEL: Record<string, string> = {
  owner: "Owner",
  operating_partner: "Operating Partner",
  partner: "Partner",
  manager: "Quản lý",
  shift_leader: "Trưởng ca",
  staff: "Nhân viên",
};
/** Who may open the page: Owner, or a Manager / Operating Partner / Partner of an active store. */
export function canUseRaises(access: Access | null) {
  return (
    !!access?.active &&
    (access.owner || access.stores.some((s) => can(access, "raises.propose", s.id)))
  );
}
/** Owner, or a Partner of at least one active store (the database checks each proposal). */
export function canDecideRaise(access: Access | null) {
  return (
    !!access?.active &&
    (access.owner || access.stores.some((s) => can(access, "raises.decide", s.id)))
  );
}
export function formatVnd(v: number | null | undefined) {
  return v === null || v === undefined ? "—" : `${v.toLocaleString("vi-VN")} đ`;
}
/** Percentage change, rounded to one decimal; null when it can't be computed. */
export function raisePercent(current: number | null, proposed: number | null) {
  if (current === null || proposed === null || current <= 0) return null;
  return Math.round(((proposed - current) / current) * 1000) / 10;
}
