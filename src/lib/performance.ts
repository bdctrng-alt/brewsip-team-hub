import { z } from "zod";
import { BULK_MAX } from "./bulk";
import { can, type Access } from "./access";
export const ruleInput = z.object({
  id: z.uuid().optional(),
  store_id: z.uuid().nullable(),
  // Blank on create: the database assigns the next VP001-style code. Never changed afterwards.
  violation_code: z.string().trim().max(50),
  violation_name: z.string().trim().min(1).max(200),
  category: z.string().trim().max(100),
  severity: z.enum(["V1", "V2", "V3", "V4"]),
  point_deduction: z.number().int().min(0).max(10000),
  description: z.string().trim().max(2000),
  active: z.boolean(),
  expected_updated_at: z.string().optional(),
});
export const reportInput = z.object({
  store_id: z.uuid(),
  employee_id: z.uuid(),
  violation_rule_id: z.uuid(),
  incident_date: z.iso.date(),
  description: z.string().trim().min(1).max(4000),
});
export const decisionInput = z.object({
  id: z.uuid(),
  status: z.enum(["approved", "rejected"]),
  reason: z.string().trim().min(1).max(2000),
  expected_updated_at: z.string(),
});
/** Written in the history when several reports are approved together. */
export const BULK_REASON = "Đồng ý với biên bản";
export const approveManyInput = z.object({
  items: z
    .array(z.object({ id: z.uuid(), expected_updated_at: z.string() }))
    .min(1)
    .max(BULK_MAX),
});
export const explanationInput = z.object({
  id: z.uuid(),
  expected_updated_at: z.string(),
  text: z.string().trim().min(1).max(4000),
});
export const cancelInput = z.object({
  id: z.uuid(),
  expected_updated_at: z.string(),
  /** Optional since 2026-12-20 (Owner): the staff explanation is enough; empty → CANCEL_DEFAULT_REASON. */
  reason: z.string().trim().max(1000),
});
export const CANCEL_DEFAULT_REASON = "Chấp nhận giải trình của nhân viên";
/** The one-tap button on a report the app filed by itself (Owner 2027-01-02, SQL 123). */
export const ASKED_BEFORE_REASON = "Đã xin phép trước";
/** SQL 77: filed by the app because no shift was registered by the deadline. The server checks it on its own. */
export function isAutoNoRegistration(v: Pick<Violation, "description" | "rule_snapshot">) {
  return (
    v.description.startsWith("Hệ thống tự ghi") &&
    !!v.rule_snapshot?.violation_name.toLowerCase().includes("không đăng ký ca")
  );
}
/** SQL 42: staff may explain while pending, or this many days after approval. */
export const EXPLAIN_DAYS = 3;
/** Until when the violator may still send / change an explanation; null = no longer. */
export function explainUntil(
  v: Pick<Violation, "status" | "approved_at">,
  days = EXPLAIN_DAYS,
): Date | "open" | null {
  if (v.status === "pending") return "open";
  if (v.status !== "approved" || !v.approved_at) return null;
  return new Date(Date.parse(v.approved_at) + days * 86400000);
}
/** "12:50 ngày 23/12" in Việt Nam time, whatever the device clock zone. */
export function vnDateTime(d: Date | string) {
  const parts = new Intl.DateTimeFormat("en-GB", {
    timeZone: "Asia/Ho_Chi_Minh",
    hour: "2-digit",
    minute: "2-digit",
    day: "2-digit",
    month: "2-digit",
    hourCycle: "h23",
  }).formatToParts(new Date(d));
  const g = (t: string) => parts.find((p) => p.type === t)?.value ?? "";
  return `${g("hour")}:${g("minute")} ngày ${g("day")}/${g("month")}`;
}
export function canExplain(v: Pick<Violation, "status" | "approved_at">, now = Date.now()) {
  const u = explainUntil(v);
  return u === "open" || (u !== null && u.getTime() > now);
}
export type ViolationNotice = {
  explain_days: number;
  mine: {
    id: string;
    name: string | null;
    incident_date: string;
    status: "pending" | "approved";
    points: number | null;
    until: string | null;
  }[];
  to_review: {
    id: string;
    name: string | null;
    incident_date: string;
    employee: string;
    store_id: string;
  }[];
};
export const reviewInput = z
  .object({
    employee_id: z.uuid(),
    month: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/),
    note: z.string().trim().min(1).max(4000),
    supersedes: z.uuid().nullable(),
    correction_reason: z.string().trim().max(2000),
  })
  .refine((v) => !v.supersedes || !!v.correction_reason, "Cần lý do điều chỉnh");
export const metricFilter = z
  .object({
    store: z.uuid().optional(),
    employee: z.uuid().optional(),
    from: z.iso.date(),
    to: z.iso.date(),
    page: z.number().int().min(1).max(10000).default(1),
  })
  .refine(
    (v) => v.from <= v.to && (Date.parse(v.to) - Date.parse(v.from)) / 86400000 <= 366,
    "Chọn khoảng thời gian không quá 366 ngày",
  );
export type Rule = z.infer<typeof ruleInput> & {
  id: string;
  updated_at: string;
  /** SQL 87: a mistake with a customer, saved with its shift. */
  customer_fault?: "self" | "manager" | "customer" | null;
  /** SQL 97: filed from the checklist, which also knows the task. */
  checklist_fault?: "ticked" | "undone" | null;
};
export type Violation = {
  id: string;
  store_id: string;
  employee_id: string;
  violation_rule_id: string;
  incident_date: string;
  description: string;
  status: "pending" | "approved" | "rejected";
  reported_by: string;
  employee_explanation: string | null;
  approved_by: string | null;
  approved_at: string | null;
  updated_at: string;
  rule_snapshot: { violation_name: string; severity: string; point_deduction: number };
  employee_name?: string;
};
/** Non-pay profile fields of the person a violation report is about. */
export type ViolatorProfile = {
  id: string;
  employee_code: string | null;
  full_name: string;
  position: string | null;
  store_id: string;
  status: string | null;
};
export type Event = {
  id: string;
  event_type: string;
  actor_id: string;
  created_at: string;
  from_status: string | null;
  to_status: string;
  explanation: string | null;
  reason: string | null;
};
export type Evidence = { id: string; path: string; created_by: string; created_at: string };
export type Metric = {
  employee_id: string;
  full_name: string;
  store_id: string;
  checklist_assigned: null;
  checklist_contributions: number;
  checklist_completed_contributions: number;
  training_assigned: number;
  training_completed: number;
  training_historical_completed: number;
  pending: number;
  approved: number;
  points: number;
};
export type StoreMetric = {
  store_id: string;
  runs: number;
  completed_runs: number;
  today_runs: number;
  today_done: number;
  active_employees: number;
  approved: number;
  pending: number;
  points: number;
  training_assigned: number;
  training_completed: number;
  training_historical_completed: number;
};
export type MetricResult = {
  rows: Metric[];
  count: number;
  stores: StoreMetric[];
  watchlist: Metric[];
};
export type Review = {
  id: string;
  employee_id: string;
  store_id: string;
  month: string;
  note: string;
  reviewer_id: string;
  created_at: string;
  revision: number;
  supersedes: string | null;
  correction_reason: string;
  metrics: Metric;
  employee_name?: string;
};
export function canManageRule(a: Access | null, store: string | null) {
  return !!a?.active && (store ? can(a, "content.manage", store) : a.owner);
}
export function canReadTeam(a: Access | null, store: string) {
  return can(a, "employees.read", store);
}
export function percentage(done: number, total: number) {
  return total ? Math.round((done / total) * 100) : null;
}
export function officialPoints(
  records: { status: string; rule_snapshot: { point_deduction: number } }[],
) {
  return records.reduce(
    (n, r) => n + (r.status === "approved" ? r.rule_snapshot.point_deduction : 0),
    0,
  );
}
export function monthRange(month: string) {
  const d = new Date(`${month}-01T00:00:00Z`);
  if (!/^\d{4}-(0[1-9]|1[0-2])$/.test(month) || !Number.isFinite(d.getTime()))
    throw new Error("Tháng không hợp lệ");
  return {
    from: `${month}-01`,
    to: new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 0)).toISOString().slice(0, 10),
  };
}
export function localDate() {
  return new Intl.DateTimeFormat("en-CA", {
    timeZone: "Asia/Ho_Chi_Minh",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).format(new Date());
}

/** Rules of this group are filed by the app from Chấm công, so the report form folds them away. */
const ATTENDANCE_GROUP = "Chuyên cần";
const GROUP_ORDER = ["Với khách", "Đồng phục", "Chuẩn bị ca", "Vệ sinh", "Thái độ"];
/** Faults to choose from in "Lập biên bản", by group. Checklist tasks have their own form. */
export function reportGroups(rules: Rule[], store: string) {
  const attendance: Rule[] = [];
  const groups = new Map<string, Rule[]>();
  for (const r of rules) {
    if (!r.active || r.customer_fault === "self" || r.checklist_fault) continue;
    if (r.store_id && r.store_id !== store) continue;
    const name = r.category?.trim() || "Khác";
    if (name === ATTENDANCE_GROUP) attendance.push(r);
    else groups.set(name, [...(groups.get(name) ?? []), r]);
  }
  const place = (name: string) => {
    if (name === "Khác") return GROUP_ORDER.length + 1;
    const i = GROUP_ORDER.indexOf(name);
    return i < 0 ? GROUP_ORDER.length : i;
  };
  return {
    attendance,
    groups: [...groups]
      .map(([name, items]) => ({ name, items }))
      .sort((a, b) => place(a.name) - place(b.name)),
  };
}
