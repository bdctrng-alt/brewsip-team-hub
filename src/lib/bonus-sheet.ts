import { z } from "zod";
import { monthSchema } from "./revenue";

// Bảng KPI & thưởng tháng (Owner spec 2026-12-17). The database computes every figure
// (private.v1_bonus_compute, same formula as bonus.ts); these are the shapes it returns.
export type Kind = "full_time" | "part_time" | "probation";
export const kindLabel: Record<Kind, string> = {
  full_time: "Full-time",
  part_time: "Part-time",
  probation: "Thử việc",
};
export type TaskLine = {
  date: string;
  shift: string;
  label: string;
  weight: number;
  result: "done" | "failed" | "missed" | "exempt" | "pending";
  reason: string | null;
  verified: boolean;
};
export const resultLabel: Record<TaskLine["result"], string> = {
  done: "Đạt",
  failed: "Không đạt",
  missed: "Không làm",
  exempt: "Miễn",
  pending: "Chưa xác nhận",
};
export type ShiftAward = {
  run_id: string;
  date: string;
  shift: string;
  revenue: number | null;
  target: number;
  amount: number;
  reason: string | null;
};
export type BonusPerson = {
  employee_id: string;
  full_name: string;
  employee_code: string | null;
  position: string | null;
  kind: Kind;
  hours: number;
  ot_hours: number;
  late_count: number;
  late_minutes: number;
  absences: number;
  abandoned: number;
  leave_days: number;
  has_hours: boolean;
  tasks_assigned: number;
  tasks_done: number;
  weight_assigned: number;
  weight_done: number;
  checklist_score: number | null;
  violation_count: number;
  violation_points: number;
  kpi_score: number;
  coef: number;
  eligible: boolean;
  ineligible_reason: string | null;
  attendance_ok: boolean;
  attendance_reason: string | null;
  attendance_coef: number;
  birthday: boolean;
  tasks: TaskLine[];
  violations: { date: string; name: string; points: number; disqualifies: boolean }[];
  performance_bonus: number;
  revenue_bonus: number;
  attendance_bonus: number;
  shift_bonus: number;
  shift_awards: ShiftAward[];
  birthday_bonus: number;
  total: number;
};
export type BonusSettings = {
  store_id: string | null;
  performance_fund: number;
  revenue_fund: number;
  revenue_target: number;
  shift_bonus: number;
  shift_target: number;
  shift_target_evening: number;
  coef_bands: { min: number; coef: number }[];
  full_time_hours: number;
  part_time_min_hours: number;
  attendance_fund: number;
  attendance_late_step: number;
  attendance_zero_on_absence: boolean;
};
export type Computed = {
  settings: BonusSettings;
  total_hours: number;
  revenue_target: number;
  revenue_actual: number | null;
  revenue_reached: boolean;
  revenue_fund: number;
  people: BonusPerson[];
  performance_paid: number;
  revenue_paid: number;
  attendance_paid: number;
  shift_paid: number;
};
export type SheetStatus = "draft" | "submitted" | "approved" | "changes_requested";
export const sheetStatusLabel: Record<SheetStatus, string> = {
  draft: "Bản nháp",
  submitted: "Chờ phê duyệt",
  approved: "Đã duyệt · Đã chốt",
  changes_requested: "Yêu cầu chỉnh sửa",
};
export type Sheet = {
  id: string;
  status: SheetStatus;
  total_hours?: number;
  revenue_actual?: number | null;
  revenue_reached?: boolean;
  performance_paid?: number;
  revenue_paid?: number;
  shift_paid?: number;
  attendance_paid?: number;
  prepared_by_name?: string | null;
  prepared_at?: string | null;
  decided_by_name?: string | null;
  decided_at?: string | null;
  decided_role?: string | null;
  decision_note?: string | null;
  reopened_by_name?: string | null;
  reopened_at?: string | null;
  reopen_reason?: string | null;
  self_prepared?: boolean;
  settings: BonusSettings;
  lines: BonusPerson[];
};
export type StoreBonus = {
  store_id: string;
  store_name: string;
  view: "full" | "self";
  can_prepare: boolean;
  can_approve: boolean;
  is_owner?: boolean;
  sheet: Sheet | null;
  live: Computed | null;
};

const num = (max: number) => z.number().min(0).max(max);
export const timesheetRow = z.object({
  employee_id: z.uuid(),
  hours: num(744),
  ot_hours: num(744),
  late_count: z.number().int().min(0).max(100),
  late_minutes: z.number().int().min(0).max(100000),
  unexcused_absences: z.number().int().min(0).max(31),
  abandoned_shifts: z.number().int().min(0).max(100),
  approved_leave_days: num(31),
  note: z.string().trim().max(1000),
});
export const timesheetInput = z.object({
  store: z.uuid(),
  month: monthSchema,
  rows: z.array(timesheetRow).max(200),
});
export const sheetSaveInput = z.object({
  store: z.uuid(),
  month: monthSchema,
  submit: z.boolean(),
});
export const sheetDecideInput = z
  .object({
    id: z.uuid(),
    action: z.enum(["approve", "request_changes"]),
    note: z.string().trim().max(2000),
  })
  .refine((v) => v.action === "approve" || v.note.length > 0, "Cần lý do khi yêu cầu chỉnh sửa");
export const sheetReopenInput = z.object({
  id: z.uuid(),
  reason: z.string().trim().min(1, "Cần lý do").max(2000),
});
export const probationInput = z.object({ employee: z.uuid(), on: z.boolean() });
export const settingsInput = z.object({
  performance_fund: num(1_000_000_000),
  revenue_fund: num(1_000_000_000),
  revenue_target: num(100_000_000_000).min(1),
  shift_bonus: num(100_000_000),
  shift_target: num(100_000_000_000),
  shift_target_evening: num(100_000_000_000),
  coef_bands: z
    .array(z.object({ min: z.number().min(0).max(100), coef: z.number().min(0).max(1) }))
    .min(1)
    .max(10),
  full_time_hours: num(744),
  part_time_min_hours: num(744),
  attendance_fund: num(1_000_000_000),
  attendance_late_step: z.number().min(0).max(1),
  attendance_zero_on_absence: z.boolean(),
});
export const shiftDetailInput = z.object({
  run: z.uuid(),
  staff: z.array(z.uuid()).max(50),
  revenue: z.number().int().min(0).max(100_000_000_000).nullable(),
});
export const taskResultInput = z.object({
  run: z.uuid(),
  item: z.uuid(),
  assigned: z.uuid().nullable(),
  result: z.enum(["done", "failed", "missed", "exempt"]).nullable(),
  reason: z.string().trim().max(1000),
});
export type RunKpi = {
  run_id: string;
  shift: string;
  run_date: string;
  can_edit: boolean;
  staff_ids: string[];
  shift_revenue: number | null;
  target: number;
  staff: { employee_id: string; full_name: string }[];
  results: {
    item_id: string;
    assigned_to: string | null;
    result: "done" | "failed" | "missed" | "exempt" | null;
    reason: string | null;
    verified_by_name: string | null;
    verified_at: string | null;
  }[];
};
export const weightLabel: Record<number, string> = {
  1: "Đơn giản (1 điểm)",
  2: "Thông thường (2 điểm)",
  3: "Quan trọng (3 điểm)",
};
