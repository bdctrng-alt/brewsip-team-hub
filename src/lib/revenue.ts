import { z } from "zod";

// KPI doanh thu & thưởng (decided by the Owner 2026-12-10): each store has a monthly revenue
// target with tiers; each tier is one bonus pool for the whole store. A Partner (or the Owner)
// sets the target, the Owner approves; a Manager/Partner enters actual revenue and splits the
// reached pool between staff; the Owner approves the split. Violation deductions come later.
const money = (max: number) => z.number().int().min(0).max(max);
export const monthSchema = z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/, "Tháng không hợp lệ");
export const tierSchema = z.object({
  percent: z.number().min(1).max(1000),
  pool: money(10_000_000_000),
});
export const targetInput = z
  .object({
    store: z.uuid(),
    month: monthSchema,
    target: money(100_000_000_000).min(1, "Nhập chỉ tiêu doanh thu"),
    tiers: z.array(tierSchema).min(1, "Cần ít nhất 1 mốc thưởng").max(10),
  })
  .refine(
    (v) => new Set(v.tiers.map((t) => t.percent)).size === v.tiers.length,
    "Các mốc phần trăm không được trùng nhau",
  );
export const decisionInput = z
  .object({ id: z.uuid(), approve: z.boolean(), note: z.string().trim().max(2000) })
  .refine((v) => v.approve || v.note.length > 0, "Cần lý do khi từ chối hoặc trả lại");
export const actualInput = z.object({ id: z.uuid(), actual: money(100_000_000_000) });
export const splitInput = z.object({
  id: z.uuid(),
  submit: z.boolean(),
  shares: z
    .array(
      z.object({
        employee_id: z.uuid(),
        amount: money(10_000_000_000),
        note: z.string().trim().max(500),
      }),
    )
    .max(200),
});

export type Tier = z.infer<typeof tierSchema>;
export type RevenueKpi = {
  id: string;
  store_id: string;
  month: string;
  target_revenue: number;
  tiers: Tier[];
  target_status: "pending" | "approved" | "rejected";
  target_note: string | null;
  actual_revenue: number | null;
  split_status: "none" | "draft" | "submitted" | "approved";
  split_note: string | null;
  /** Who proposed the target / the split: they may not approve it themselves. */
  set_by?: string | null;
  split_by?: string | null;
  reached: { percent_achieved: number; tier: Tier | null; pool: number } | null;
};
export type StoreMonth = {
  store_id: string;
  store_name: string;
  /** full: Owner/OP/Partner/Manager · leader: Trưởng ca (store target, no money per person) · self: Nhân viên. */
  view?: "full" | "leader" | "self";
  can_set: boolean;
  can_split: boolean;
  /** Owner, or an Operating Partner the Owner delegated approvals to at this store. */
  can_approve?: boolean;
  kpi: RevenueKpi | null;
  shares: {
    employee_id: string;
    employee_name: string;
    amount: number;
    deduction: number;
    note: string | null;
  }[];
  staff: {
    employee_id: string;
    full_name: string;
    position: string | null;
    birthday?: boolean;
    birth_day?: number | null;
  }[];
};

// "300000000" -> "300.000.000" while typing; digits only are kept.
export const dots = (raw: string) => raw.replace(/\D/g, "").replace(/\B(?=(\d{3})+(?!\d))/g, ".");
// Owner (2026-12-10): staff get 100.000 đ in their birthday month, on top of the revenue bonus.
export const BIRTHDAY_BONUS = 100_000;
export const vnd = (n: number | null | undefined) =>
  n === null || n === undefined ? "—" : `${new Intl.NumberFormat("vi-VN").format(n)} đ`;

// Mirrors private.v1_kpi_reached: highest tier whose percent is reached.
export function reachedTier(target: number, actual: number | null, tiers: Tier[]) {
  if (actual === null || target <= 0) return null;
  const pct = (actual * 100) / target;
  const tier = [...tiers].sort((a, b) => b.percent - a.percent).find((t) => t.percent <= pct);
  return { percent_achieved: Math.round(pct * 10) / 10, tier: tier ?? null, pool: tier?.pool ?? 0 };
}
export const targetStatusLabel = {
  pending: "Chờ Owner duyệt",
  approved: "Đã duyệt",
  rejected: "Bị từ chối",
} as const;
export const splitStatusLabel = {
  none: "Chưa chia",
  draft: "Đang chia (nháp)",
  submitted: "Chờ Owner duyệt",
  approved: "Owner đã duyệt",
} as const;
