import { z } from "zod";
import { slotSchema, type Slot } from "./checklist";

/**
 * SQL 87: a mistake with a customer costs points when the manager or the customer finds it, and the
 * bonus of that shift only. Owner 2026-12-29: no list of its own any more, it is one of the faults in
 * "Lập biên bản"; whoever notices it writes in the Zalo group, which costs nothing.
 */
export const MISTAKES = {
  missing: "Thiếu topping hoặc thiếu món",
  wrong: "Làm sai món",
  quality: "Pha chưa đạt",
  service: "Phục vụ chậm hoặc thái độ",
  other: "Lỗi khác với khách",
} as const;
export type MistakeKind = keyof typeof MISTAKES;
export type FoundBy = "self" | "manager" | "customer";

export const mistakesInput = z.object({
  store: z.uuid(),
  month: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/),
});
export const mistakeInput = z.object({
  store: z.uuid(),
  employee: z.uuid(),
  date: z.iso.date(),
  slot: slotSchema,
  kind: z.enum(["missing", "wrong", "quality", "service", "other"]),
  found_by: z.enum(["manager", "customer"]),
  note: z.string().trim().max(1000),
});
export type MistakeInput = z.infer<typeof mistakeInput>;

export type Mistake = {
  id: string;
  employee_id: string;
  name: string;
  date: string;
  slot: Slot;
  kind: MistakeKind;
  found_by: FoundBy;
  note: string;
  at: string;
  by_name: string | null;
  mine: boolean;
  violation_id: string | null;
  status: "pending" | "approved" | "rejected" | null;
  points: number | null;
};
export type MistakesData = {
  /** Trưởng ca and up: may write about somebody else. */
  can_report: boolean;
  /** Quản lý and up: points come off at once, and a line may be removed. */
  can_manage: boolean;
  now_slot: Slot;
  /** The caller's own profile at this store. */
  me: string | null;
  /** Own reports of the caller in the month shown, and how many a month cost nothing. */
  my_self: number;
  self_free: number;
  points: { self: number | null; manager: number | null; customer: number | null };
  shift_bonus: number;
  people: { id: string; name: string }[];
  items: Mistake[];
};
