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
  /** Approved salary advances of the month, deducted (SQL 20). */
  advance?: number;
  adjust: number;
  adjust_reason: string | null;
  total: number;
  /** Why the pay is split: joined, left, moved store or changed pay mid-month (SQL 55). */
  pay_note?: string | null;
  month?: string;
  store_name?: string;
};
export type PaySettings = { meal_allowance: number; meal_min_hours: number; ot_multiplier: number };
/** One stretch of work that earned meals (SQL 103). */
export type MealDay = { date: string; from: string; to: string; meals: number };
export const mealDaysInput = z.object({
  store: z.uuid(),
  month: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/),
  employee: z.uuid(),
});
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

/** One store of the signed-in person's pay earned up to today (SQL 35, brewsip_my_pay_month). */
export type MyStorePay = {
  store_id: string;
  store_name: string;
  home: boolean;
  position: string | null;
  base_salary: number;
  hourly_rate: number;
  up_to: string;
  days: number;
  days_in_month: number;
  base_earned: number;
  hours: number;
  hour_pay: number;
  ot_hours: number;
  ot_pay: number;
  earned: number;
  advance: number;
  pay_note?: string | null;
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
export const myPayInput = z.object({ month });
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

/** Same total the database stores: base + OT + meals + bonus − advances + adjustment. */
export function lineTotal(
  l: Pick<PayLine, "base_pay" | "ot_pay" | "meal_pay" | "bonus" | "adjust" | "advance">,
) {
  return l.base_pay + l.ot_pay + l.meal_pay + l.bonus - (l.advance ?? 0) + l.adjust;
}
/** "1.250.000" style digits → number; "-200.000" allowed for deductions. */
export function parseMoney(s: string) {
  const neg = /^\s*-/.test(s);
  const n = Number(s.replace(/[^\d]/g, "") || 0);
  return neg ? -n : n;
}

// ───────────── Ứng lương (SQL 20) ─────────────
export type Advance = {
  id: string;
  store_id: string;
  employee_id: string;
  full_name: string;
  month: string;
  amount: number;
  reason: string | null;
  earned: number;
  limit: number;
  status: "pending" | "approved" | "rejected" | "cancelled";
  requested_at: string;
  decided_by_name: string | null;
  decided_at: string | null;
  decision_note: string | null;
};
export type AdvanceQuote = {
  month: string;
  today: string;
  earned: number;
  limit: number;
  percent: number;
  from_day: number;
  per_month: number;
  hours: number;
  can_request: boolean;
  blocked_reason: string | null;
};
export type AdvanceMine =
  { employee: false } | { employee: true; quote: AdvanceQuote; requests: Advance[] };
export const ADVANCE_STATUS: Record<Advance["status"], string> = {
  pending: "Chờ duyệt",
  approved: "Đã duyệt",
  rejected: "Từ chối",
  cancelled: "Đã hủy",
};
export const advanceStoreInput = z.object({ store: z.uuid() });
export const advanceRequestInput = z.object({
  store: z.uuid(),
  amount: z.number().int().min(1000, "Số tiền tối thiểu 1.000 đ").max(1_000_000_000),
  reason: z.string().trim().max(500),
});
export const advanceListInput = z.object({ store: z.uuid(), month });
export const advanceDecideInput = z
  .object({ id: z.uuid(), approve: z.boolean(), note: z.string().trim().max(1000) })
  .refine((d) => d.approve || d.note.length > 0, { message: "Cần ghi lý do khi từ chối" });
export const advanceSettingsInput = z.object({
  percent: z.number().min(0).max(100),
  from_day: z.number().int().min(1).max(28),
  per_month: z.number().int().min(0).max(5),
});

// ───────────── Lương ngày lễ (SQL 106) ─────────────
export type Holiday = {
  id: string;
  store_id: string;
  store_name: string;
  day: string;
  multiplier: number;
};
/** "1,5", "1.5" or "x3" as typed → number; NaN when it is not one. */
export function parseMultiplier(s: string) {
  const t = s
    .trim()
    .replace(/^[x×]\s*/i, "")
    .replace(",", ".");
  return /^\d+(\.\d{1,2})?$/.test(t) ? Number(t) : NaN;
}
/** 1.5 → "1,5" */
export const timesText = (n: number) => String(n).replace(".", ",");
/** SQL 113: what everybody at the store may see of it. */
export type HolidayDay = Omit<Holiday, "id">;
export const holidayDaysInput = z.object({ from: z.iso.date(), to: z.iso.date() });
/** One line per day and multiplier: "Ngày 1/1 (hôm nay): lương giờ x3 ở Cát Linh, Thái Phiên". */
export function holidayLines(list: HolidayDay[], today: string, withStore: boolean) {
  const lines = new Map<string, { text: string; stores: string[] }>();
  for (const h of list) {
    const k = `${h.day}|${h.multiplier}`;
    const [, m, d] = h.day.split("-").map(Number);
    const line = lines.get(k) ?? {
      text: `Ngày ${d}/${m}${h.day === today ? " (hôm nay)" : ""}: lương giờ x${timesText(h.multiplier)}`,
      stores: [],
    };
    line.stores.push(h.store_name);
    lines.set(k, line);
  }
  return [...lines.values()].map((l) =>
    withStore ? `${l.text} ở ${l.stores.join(", ")}` : l.text,
  );
}
export const holidaySaveInput = z.object({
  stores: z.array(z.uuid()).min(1, "Chọn ít nhất một cửa hàng").max(50),
  day: z.iso.date("Chọn ngày lễ"),
  multiplier: z
    .number()
    .gt(1, "Mức nhân phải lớn hơn 1 và không quá 10")
    .max(10, "Mức nhân phải lớn hơn 1 và không quá 10"),
});
