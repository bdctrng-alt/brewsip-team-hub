import { z } from "zod";
import { can, type Access, type Role } from "./access";
export const kinds = {
  shift: "Ca làm việc",
  opening: "Mở ca",
  handover: "Giao ca",
  closing: "Đóng ca",
} as const;
/** ISO weekdays: 1 = Thứ 2 … 7 = Chủ nhật. */
export const WEEKDAYS = [
  [1, "T2"],
  [2, "T3"],
  [3, "T4"],
  [4, "T5"],
  [5, "T6"],
  [6, "T7"],
  [7, "CN"],
] as const;
export function weekdayText(days: readonly number[] | undefined) {
  if (!days?.length || days.length === 7) return "";
  return WEEKDAYS.filter(([d]) => days.includes(d))
    .map(([, l]) => l)
    .join(", ");
}
/** ISO weekday of a YYYY-MM-DD date, matching Postgres extract(isodow). */
export function isoWeekday(date: string) {
  const d = new Date(`${date}T00:00:00Z`).getUTCDay();
  return d === 0 ? 7 : d;
}
/** Tasks a run on this date will contain (the database snapshots the same set). */
export function itemsForDate<T extends { weekdays?: number[] | undefined }>(
  items: T[],
  date: string,
) {
  const day = isoWeekday(date);
  return items.filter((i) => !i.weekdays?.length || i.weekdays.includes(day));
}
// N2 (Owner 2026-12-11): shared approval states. "rejected" and "changes_requested" are set only by
// the approver (brewsip_training_decide); the author edits and sends again ("Gửi duyệt").
export const statuses = {
  draft: "Bản nháp",
  review: "Chờ duyệt",
  changes_requested: "Cần sửa lại",
  rejected: "Từ chối",
  published: "Đã duyệt",
  archived: "Ngừng dùng",
} as const;
export type MaterialStatus = keyof typeof statuses;
/** Statuses an author may choose in the form. */
export const authorStatuses = ["draft", "review", "published", "archived"] as const;
export const materialDecision = z.object({
  id: z.uuid(),
  action: z.enum(["reject", "request_changes"]),
  note: z.string().trim().min(1, "Cần lý do").max(2000),
});
export const pathSchema = z
  .string()
  .max(500)
  .regex(
    /^[a-f0-9-]{36}\/(materials|runs|initiative)\/[a-f0-9-]{36}\/[a-f0-9-]{36}\.(pdf|jpg|png|webp|mp4|webm)$/,
  );
export const materialInput = z.object({
  id: z.uuid().optional(),
  expected_revision: z.number().int().positive().optional(),
  store_id: z.uuid(),
  category_id: z.uuid().nullable(),
  title: z.string().trim().min(1).max(200),
  description: z.string().max(2000),
  body: z.string().max(100000),
  video_url: z.union([
    z.literal(""),
    z.url().refine((v) => v.startsWith("https://"), "Chỉ dùng HTTPS"),
  ]),
  status: z.enum(["draft", "review", "published", "archived"]),
  target_roles: z.array(z.enum(["partner", "manager", "shift_leader", "staff"])).min(1),
  attachment_paths: z.array(pathSchema).max(20),
  sort_order: z.number().int().min(0),
});
export type MaterialInput = z.infer<typeof materialInput>;
export type Material = Omit<MaterialInput, "id" | "status"> & {
  id: string;
  status: MaterialStatus;
  review_note?: string | null;
  reviewed_by?: string | null;
  reviewed_at?: string | null;
  revision: number;
  created_by: string;
  updated_at: string;
  submitted_by?: string | null;
  approved_by?: string | null;
  approved_at?: string | null;
};
/**
 * Who may approve (publish) a training material: the Owner, or an Operating Partner the Owner
 * delegated at that store, but never the person who wrote or submitted it. The database enforces
 * the same rule.
 */
export function canApproveMaterial(
  access: Access | null,
  m: Pick<Material, "store_id" | "created_by" | "submitted_by"> | null,
  storeId: string,
) {
  if (!can(access, "content.approve", storeId)) return false;
  if (access?.owner) return true;
  // A new material is the approver's own draft; it needs someone else to approve it.
  return !!m && m.created_by !== access?.userId && m.submitted_by !== access?.userId;
}
export const itemSchema = z.object({
  id: z.uuid(),
  label: z.string().trim().min(1).max(500),
  required: z.boolean(),
  evidence_required: z.boolean(),
  /** Target time shown next to the task, e.g. "15h30". */
  time: z.string().trim().max(20).optional(),
  /** Days the task applies (1 = Thứ 2 … 7 = CN); empty = every day. */
  weekdays: z.array(z.number().int().min(1).max(7)).max(7).optional(),
  /** KPI weight set by the Owner: 1 đơn giản, 2 thông thường (default), 3 quan trọng. */
  weight: z.number().int().min(1).max(3).optional(),
  // SQL 61: checklist theo ca.
  guide: z.string().trim().max(2000).optional(),
  category: z.string().trim().max(60).optional(),
  priority: z.enum(["low", "normal", "high"]).optional(),
  /** false = must be done in its own shift (chốt két, đóng cửa); missing = may be handed over. */
  transferable: z.boolean().optional(),
  assignee: z.uuid().optional(),
  /** Uses ingredients: whoever does it confirms standard and SOP, and the expiry is recorded. */
  food: z.boolean().optional(),
  standard: z.string().trim().max(1000).optional(),
  shelf_hours: z.number().min(0.5).max(2000).optional(),
});
export type ChecklistItem = z.infer<typeof itemSchema>;
export const templateInput = z.object({
  id: z.uuid().optional(),
  expected_version: z.number().int().positive().optional(),
  store_id: z.uuid(),
  name: z.string().trim().min(1).max(200),
  kind: z.enum(["shift", "opening", "handover", "closing"]),
  slot: z.enum(["morning", "afternoon", "evening"]).nullish(),
  is_active: z.boolean(),
  items: z
    .array(itemSchema)
    .min(1)
    .max(100)
    .refine((items) => new Set(items.map((i) => i.id)).size === items.length, "Hạng mục trùng ID"),
});
export type TemplateInput = z.infer<typeof templateInput>;
export type Template = TemplateInput & {
  id: string;
  version: number;
  created_by: string;
  updated_at: string;
};
export type Run = {
  id: string;
  store_id: string;
  template_id: string;
  run_date: string;
  shift: string;
  kind: keyof typeof kinds;
  status: "open" | "completed";
  created_by: string;
  completed_at: string | null;
  template_snapshot: Template;
  /** "Khách đông" and "Ghi chú" for the whole shift. */
  busy?: boolean;
  note?: string | null;
};
export type ItemResponse = {
  id: string;
  run_id: string;
  item_id: string;
  completed: boolean;
  performed_by: string;
  performed_at: string;
  updated_at?: string;
  note: string;
  evidence_paths: string[];
};
export type Completion = {
  id: string;
  material_id: string;
  material_revision: number;
  completed_at: string;
  material_snapshot: Material;
  user_id: string;
};
export type Category = { id: string; store_id: string; name: string; is_archived: boolean };
export function currentCompletion(
  material: Pick<Material, "id" | "revision">,
  completions: Pick<Completion, "material_id" | "material_revision">[],
) {
  return completions.some(
    (c) => c.material_id === material.id && c.material_revision === material.revision,
  );
}
export function completionReady(
  items: ChecklistItem[],
  responses: Pick<ItemResponse, "item_id" | "completed" | "evidence_paths">[],
) {
  return items.every(
    (i) =>
      !i.required ||
      responses.some(
        (r) =>
          r.item_id === i.id &&
          r.completed &&
          (!i.evidence_required || r.evidence_paths.length > 0),
      ),
  );
}
export function fileExtension(type: string) {
  return (
    {
      "application/pdf": "pdf",
      "image/jpeg": "jpg",
      "image/png": "png",
      "image/webp": "webp",
      "video/mp4": "mp4",
      "video/webm": "webm",
    } as Record<string, string>
  )[type];
}
// Roles a training material can target. An Operating Partner reads everything a Manager reads.
export const operationalRoles: Exclude<Role, "owner" | "operating_partner">[] = [
  "partner",
  "manager",
  "shift_leader",
  "staff",
];
