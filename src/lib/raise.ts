import { z } from "zod";
import { can, type Access } from "./access";

// Xét tăng lương: a store Manager proposes, only an active Owner approves (decided 2026-12-10).
// Violations are never part of a raise decision: they affect KPI points only.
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
    approve: z.boolean(),
    note: z.string().trim().max(2000),
    effective_date: z.union([z.iso.date(), z.literal("")]),
  })
  .refine((v) => v.approve || v.note.length > 0, "Cần lý do khi từ chối");
export const raiseFilter = z.object({
  store: z.uuid().optional(),
  status: z.enum(["pending", "approved", "rejected", "cancelled"]).optional(),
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
  current_base_salary: number | null;
  current_hourly_rate: number | null;
  proposed_base_salary: number | null;
  proposed_hourly_rate: number | null;
  reason: string;
  facts: RaiseFacts;
  status: "pending" | "approved" | "rejected" | "cancelled";
  decided_by: string | null;
  decided_at: string | null;
  decision_note: string | null;
  effective_date: string | null;
  created_at: string;
  total: number;
};
export const RAISE_STATUS: Record<RaiseProposal["status"], string> = {
  pending: "Chờ Owner duyệt",
  approved: "Đã duyệt",
  rejected: "Từ chối",
  cancelled: "Đã hủy",
};
/** Who may open the page: Owner, or a Manager / Operating Partner / Partner of an active store. */
export function canUseRaises(access: Access | null) {
  return (
    !!access?.active &&
    (access.owner || access.stores.some((s) => can(access, "raises.propose", s.id)))
  );
}
export function canDecideRaise(access: Access | null) {
  return !!access?.active && access.owner;
}
export function formatVnd(v: number | null | undefined) {
  return v === null || v === undefined ? "—" : `${v.toLocaleString("vi-VN")} đ`;
}
/** Percentage change, rounded to one decimal; null when it can't be computed. */
export function raisePercent(current: number | null, proposed: number | null) {
  if (current === null || proposed === null || current <= 0) return null;
  return Math.round(((proposed - current) / current) * 1000) / 10;
}
