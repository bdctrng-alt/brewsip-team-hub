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
    /^[a-f0-9-]{36}\/(materials|runs|initiative|bills)\/[a-f0-9-]{36}\/[a-f0-9-]{36}\.(pdf|jpg|png|webp|mp4|webm)$/,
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
  /** Stores that use it (SQL 115). Only the Owner sends it. */
  stores: z.array(z.uuid()).min(1).max(100).optional(),
});
export type MaterialInput = z.infer<typeof materialInput>;
/** SQL 115: which stores use a material, whether the signed-in person has to learn it, and may change it. */
export type MaterialUse = {
  stores: { id: string; name: string }[];
  learn: boolean;
  can_edit: boolean;
};
export type Material = Omit<MaterialInput, "id" | "status" | "stores"> & {
  id: string;
  use?: MaterialUse;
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
  /** Only in old versions, not shown or typed any more (Owner 2026-12-28): a task is due by the end of its shift. */
  time: z.string().trim().max(20).optional(),
  /** Days the task applies (1 = Thứ 2 … 7 = CN); empty = every day. */
  weekdays: z.array(z.number().int().min(1).max(7)).max(7).optional(),
  /** Level for the KPI: 1 nhẹ, 2 vừa (default), 3 nặng. Points per level: bonus_settings.checklist_points. */
  weight: z.number().int().min(1).max(3).optional(),
  // SQL 61: checklist theo ca.
  guide: z.string().trim().max(2000).optional(),
  category: z.string().trim().max(60).optional(),
  priority: z.enum(["low", "normal", "high"]).optional(),
  /** false = must be done in its own shift (chốt két, đóng cửa); missing = may be handed over. */
  transferable: z.boolean().optional(),
  /** SQL 101: nobody can tick it before its shift starts, or before open_from (bật đèn từ 16:30). */
  no_early: z.boolean().optional(),
  open_from: z
    .string()
    .regex(/^([01]\d|2[0-3]):[0-5]\d$/)
    .optional(),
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
/** The same template for another store: switched off, tasks with their own ids, nobody in charge (people belong to a store). */
export function templateCopy(t: Template, store_id: string): TemplateInput {
  return {
    store_id,
    name: t.name,
    kind: t.kind,
    slot: t.slot,
    is_active: false,
    items: t.items.map(({ time: _, assignee: __, ...i }) => ({ ...i, id: crypto.randomUUID() })),
  };
}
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

/** Questions at the end of a material (SQL 108). `right` counts from 0 and only reaches whoever edits them. */
export const quizInput = z.object({
  id: z.uuid(),
  questions: z
    .array(
      z.object({
        q: z.string().trim().min(1, "Câu hỏi còn trống").max(500),
        options: z.array(z.string().trim().min(1, "Đáp án còn trống").max(300)).min(2).max(5),
        right: z.number().int().min(0).max(4),
        hint: z.string().trim().max(300),
      }),
    )
    .max(30),
});
export type QuizDraft = z.infer<typeof quizInput>["questions"][number];
export type Quiz = { questions: Pick<QuizDraft, "q" | "options">[]; can_answer: boolean };
export type QuizResult = { passed: boolean; wrong: { i: number; hint: string }[] };
export type MaterialReaders = {
  people: { user_id: string; name: string; role: string; done_at: string | null; tries: number }[];
};
type Block = { kind: "head" | "text"; text: string } | { kind: "list"; items: string[] };
/** Splits a material's text into headings ("## "), bullets ("- ") and paragraphs. */
/** A text with three headings or more is read as cards, one per heading (Owner 2026-12-31: a long page puts staff off). null = one page. */
export function bodyCards(text: string): string[] | null {
  const cards = text
    .split(/\r?\n(?=## )/)
    .map((x) => x.trim())
    .filter(Boolean);
  return cards.filter((x) => x.startsWith("## ")).length >= 3 ? cards : null;
}
export function bodyBlocks(text: string): Block[] {
  const out: Block[] = [];
  let fresh = true;
  for (const line of text.split(/\r?\n/)) {
    const last = out[out.length - 1];
    if (!line.trim()) fresh = true;
    else if (line.startsWith("## ")) out.push({ kind: "head", text: line.slice(3).trim() });
    else if (line.startsWith("- ")) {
      if (last?.kind === "list") last.items.push(line.slice(2).trim());
      else out.push({ kind: "list", items: [line.slice(2).trim()] });
    } else if (last?.kind === "text" && !fresh) last.text += `\n${line}`;
    else out.push({ kind: "text", text: line });
    if (line.trim()) fresh = false;
  }
  return out;
}
