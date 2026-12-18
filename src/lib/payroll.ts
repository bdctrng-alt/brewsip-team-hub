import { z } from "zod";

// Bảng lương tháng (Owner spec 2026-12-17/18, SQL 19). The database computes every number and
// checks who may see each person's pay; these are its shapes.

export type PayLine = {
  employee_id: string;
  full_name: string;
  pay_type: "hourly" | "monthly" | "mixed" | "none";
  hourly_rate: number;
  base_salary: number;
  hours: number;
  ot_hours: number;
  base_pay: number;
  ot_pay: number;
  meal_count: number;
  meal_pay: number;
  bonus: number;
  adjust: number;
  adjust_reason: string | null;
  total: number;
  month?: string;
  store_name?: string;
};
export type PaySettings = { meal_allowance: number; meal_min_hours: number; ot_multiplier: number };
export type PaySheet = {
  id: string;
  status: "draft" | "submitted" | "approved" | "changes_requested";
  bonus_status: string | null;
  prepared_by_name: string | null;
  prepared_at: string;
  decided_by_name: string | null;
  decided_at: string | null;
  decision_note: string | null;
  reopened_by_name: string | null;
  reopened_at: string | null;
  reopen_reason: string | null;
};
export type PayMonth = {
  store_id: string;
  month: string;
  can_prepare: boolean;
  can_approve: boolean;
  settings: PaySettings;
  bonus_status: string | null;
  sheet: PaySheet | null;
  lines: PayLine[];
};

export const PAY_STATUS: Record<PaySheet["status"], string> = {
  draft: "Nháp",
  submitted: "Chờ duyệt",
  approved: "Đã duyệt",
  changes_requested: "Cần sửa lại",
};
export const PAY_TYPE: Record<PayLine["pay_type"], string> = {
  hourly: "Theo giờ",
  monthly: "Lương cứng",
  mixed: "Lương cứng + theo giờ",
  none: "Chưa có lương",
};

const month = z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/, "Tháng không hợp lệ");
export const payMonthInput = z.object({ store: z.uuid(), month });
export const paySaveInput = z.object({
  store: z.uuid(),
  month,
  submit: z.boolean(),
  adjust: z
    .array(
      z
        .object({
          employee_id: z.uuid(),
          adjust: z.number().int().min(-100_000_000).max(100_000_000),
          reason: z.string().trim().max(500),
        })
        .refine((a) => a.adjust === 0 || a.reason.length > 0, {
          message: "Cần ghi lý do cho khoản cộng/trừ",
        }),
    )
    .max(500),
});
export const payDecideInput = z
  .object({
    id: z.uuid(),
    action: z.enum(["approve", "request_changes"]),
    note: z.string().trim().max(1000),
  })
  .refine((d) => d.action === "approve" || d.note.length > 0, {
    message: "Cần lý do khi yêu cầu chỉnh sửa",
  });
export const payReopenInput = z.object({
  id: z.uuid(),
  reason: z.string().trim().min(1, "Cần ghi lý do mở lại").max(1000),
});
export const paySettingsInput = z.object({
  meal_allowance: z.number().int().min(0).max(1_000_000),
  meal_min_hours: z.number().min(0).max(24),
  ot_multiplier: z.number().min(1).max(5),
});

/** Same total the database stores: base + OT + meals + bonus + adjustment. */
export function lineTotal(
  l: Pick<PayLine, "base_pay" | "ot_pay" | "meal_pay" | "bonus" | "adjust">,
) {
  return l.base_pay + l.ot_pay + l.meal_pay + l.bonus + l.adjust;
}
/** "1.250.000" style digits → number; "-200.000" allowed for deductions. */
export function parseMoney(s: string) {
  const neg = /^\s*-/.test(s);
  const n = Number(s.replace(/[^\d]/g, "") || 0);
  return neg ? -n : n;
}
