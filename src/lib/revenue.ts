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
    /** false = "Lưu nháp" (Bản nháp); true = send for approval (an Owner's own target is approved at once). */
    submit: z.boolean().default(true),
  })
  .refine(
    (v) => new Set(v.tiers.map((t) => t.percent)).size === v.tiers.length,
    "Các mốc phần trăm không được trùng nhau",
  );
export const decisionAction = z.enum(["approve", "reject", "request_changes"]);
export type DecisionAction = z.infer<typeof decisionAction>;
export const decisionInput = z
  .object({ id: z.uuid(), action: decisionAction, note: z.string().trim().max(2000) })
  .refine(
    (v) => v.action === "approve" || v.note.length > 0,
    "Cần lý do khi từ chối hoặc yêu cầu chỉnh sửa",
  );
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
  target_status: TargetStatus;
  target_note: string | null;
  /** Absent for Nhân viên: they see the target and tiers, never the revenue figure. */
  actual_revenue?: number | null;
  split_status: SplitStatus;
  split_note: string | null;
  /** Who decided, as recorded by the database (owner / operating_partner), never assumed. */
  target_decided_role?: ApproverRole | null;
  target_decided_by_name?: string | null;
  target_decided_at?: string | null;
  split_decided_role?: ApproverRole | null;
  split_decided_by_name?: string | null;
  split_decided_at?: string | null;
  set_by_name?: string | null;
  split_by_name?: string | null;
  /** Who proposed the target / the split: they may not approve it themselves. */
  set_by?: string | null;
  split_by?: string | null;
  reached: { percent_achieved: number; tier: Tier | null; pool: number } | null;
  /** SQL 127: where actual_revenue comes from (from 01/2027: approved shifts first). */
  actual_source?: "shifts" | "manual" | null;
  /** SQL 127b: progress against the day-by-day plan; absent on an older database. */
  progress?: MonthProgress | null;
};
/**
 * SQL 127b (Owner 2027-01-02): the month target split evenly over the days of the month. The plan
 * counts to the end of yesterday (Hanoi time) and is compared with the approved shifts up to then.
 */
export type MonthProgress = {
  actual: number | null;
  source: "shifts" | "manual" | null;
  as_of: string;
  days_in_month: number;
  days_elapsed: number;
  days_left: number;
  plan_per_day: number;
  plan_to_date: number;
  done_to_date: number;
  progress_percent: number | null;
  ahead_by: number | null;
  month_percent: number;
  need_per_day: number | null;
  next_tier: { percent: number; pool: number; revenue: number } | null;
  to_next_tier: number | null;
  pending: number;
  pending_count: number;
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
  /** SQL 120: ceiling of the monthly revenue fund. */
  revenue_max?: number;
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
    /** R4: false for Quản lý / Operating Partner / Partner / Owner — never in the store pool. */
    eligible?: boolean;
    self?: boolean;
  }[];
};
export type BonusHistoryRow = {
  month: string;
  store_name: string;
  amount: number;
  deduction: number;
  note: string | null;
  approved_at: string | null;
};

// "300000000" -> "300.000.000" while typing; digits only are kept.
export const dots = (raw: string) => raw.replace(/\D/g, "").replace(/\B(?=(\d{3})+(?!\d))/g, ".");
// Owner (2026-12-10): staff get 100.000 đ in their birthday month, on top of the revenue bonus.
export const BIRTHDAY_BONUS = 100_000;
export const vnd = (n: number | null | undefined) =>
  n === null || n === undefined ? "—" : `${new Intl.NumberFormat("vi-VN").format(n)} đ`;

/** "1,5" or "1.5" -> 1.5; NaN when empty or not a number. */
export const parsePercent = (raw: string) => {
  const v = raw.trim().replace(",", ".");
  return v === "" ? NaN : Number(v);
};
const clean = (n: number) => Math.round(n * 100) / 100; // drop floating-point dust
/** Revenue the store must reach for a tier. */
export const tierRevenue = (target: number, percent: number) =>
  Math.ceil(clean((target * percent) / 100));
/** Most a store can get from the monthly revenue fund; the database sends the real figure (SQL 120). */
export const REVENUE_MAX = 2_000_000;
/** A bonus typed as a % is a % of that ceiling; only the amount in đồng is saved. */
export const poolFromRate = (max: number, rate: number) => Math.round(clean((max * rate) / 100));
export const rateFromPool = (max: number, pool: number) =>
  max > 0 ? clean((pool * 100) / max) : 0;
/** Owner 2027-01-01: the whole fund at 100% of the target, lower tiers in proportion (90% → 90%). */
export const suggestedRate = (percent: number) =>
  percent > 0 ? Math.min(100, clean(percent)) : null;

/** 5152516 → "5,2 triệu"; under one million in đồng. */
export const million = (n: number) => {
  const a = Math.abs(n);
  if (a < 1_000_000) return vnd(a);
  const v = Math.round(a / 100_000) / 10;
  return `${String(v).replace(".", ",")} triệu`;
};
const pctText = (n: number) => `${String(n).replace(".", ",")}%`;

/** The lines of the month revenue screen (Owner 2027-01-02), in the order they are shown. */
export function progressLines(p: MonthProgress, target: number, month: string) {
  const over = p.days_left <= 0;
  const reachedTarget = (p.actual ?? 0) >= target;
  let main: string;
  if (over) main = `Cả tháng đạt ${pctText(p.month_percent)} mục tiêu.`;
  else if (p.progress_percent === null || p.ahead_by === null)
    main = "Tháng mới bắt đầu, từ ngày mai app so với kế hoạch từng ngày.";
  else if (p.ahead_by >= 0)
    main = `Tiến độ đến hết hôm qua: ${pctText(p.progress_percent)}, nhanh ${million(p.ahead_by)} so với kế hoạch.`;
  else
    main = `Tiến độ đến hết hôm qua: ${pctText(p.progress_percent)}, chậm ${million(-p.ahead_by)} so với kế hoạch.`;
  const done = `${vnd(p.actual ?? 0)} trên ${vnd(target)} (${pctText(p.month_percent)} cả tháng)`;
  const perDay =
    over || reachedTarget || p.need_per_day === null
      ? null
      : `khoảng ${million(p.need_per_day)} để đạt ${million(target)}`;
  const tier = p.next_tier
    ? `${pctText(p.next_tier.percent)} (${million(p.next_tier.revenue)}), còn thiếu ${million(p.to_next_tier ?? 0)}`
    : "đã đạt mốc thưởng cao nhất";
  const note =
    p.source === "manual"
      ? month < "2027-01"
        ? "Doanh thu do Quản lý nhập tay."
        : "Đang dùng số nhập tay vì tháng này chưa có ca nào được duyệt."
      : `Chỉ tính các ca đã duyệt.${
          p.pending_count > 0 ? ` ${p.pending_count} ca đang chờ duyệt (${vnd(p.pending)}).` : ""
        }`;
  return { main, done, perDay, tier, note };
}

// Mirrors private.v1_kpi_reached: highest tier whose percent is reached.
export function reachedTier(target: number, actual: number | null, tiers: Tier[]) {
  if (actual === null || target <= 0) return null;
  const pct = (actual * 100) / target;
  const tier = [...tiers].sort((a, b) => b.percent - a.percent).find((t) => t.percent <= pct);
  return { percent_achieved: Math.round(pct * 10) / 10, tier: tier ?? null, pool: tier?.pool ?? 0 };
}
export type TargetStatus = "draft" | "pending" | "approved" | "rejected" | "changes_requested";
export type SplitStatus =
  "none" | "draft" | "submitted" | "approved" | "rejected" | "changes_requested";
export type ApproverRole = "owner" | "operating_partner" | "partner";
// N2 (Owner 2026-12-11): one shared set of approval states.
export const targetStatusLabel: Record<TargetStatus, string> = {
  draft: "Bản nháp",
  pending: "Chờ duyệt",
  approved: "Đã duyệt",
  rejected: "Từ chối",
  changes_requested: "Cần sửa lại",
};
export const splitStatusLabel: Record<SplitStatus, string> = {
  none: "Chưa chia",
  draft: "Bản nháp",
  submitted: "Chờ duyệt",
  approved: "Đã duyệt",
  rejected: "Từ chối",
  changes_requested: "Cần sửa lại",
};
/** L4: show who actually decided and in what capacity, never a default "Owner". */
export const approverRoleLabel: Record<ApproverRole, string> = {
  owner: "Owner",
  operating_partner: "Operating Partner, được Owner ủy quyền",
  partner: "Partner",
};
export function decidedLine(
  status: string,
  name: string | null | undefined,
  role: string | null | undefined,
  at: string | null | undefined,
) {
  if (!at) return "";
  const verb =
    status === "approved"
      ? "Đã duyệt"
      : status === "rejected"
        ? "Từ chối"
        : status === "changes_requested" || status === "draft"
          ? "Yêu cầu sửa lại"
          : "Quyết định";
  const r = role && role in approverRoleLabel ? approverRoleLabel[role as ApproverRole] : "";
  return `${verb} bởi ${name ?? "—"}${r ? ` (${r})` : ""} · ${new Date(at).toLocaleString("vi-VN")}`;
}
export const splitEditable = (s: SplitStatus) =>
  s === "none" || s === "draft" || s === "rejected" || s === "changes_requested";
