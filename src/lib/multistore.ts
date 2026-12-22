import { z } from "zod";

/** One extra store where an employee also works (SQL 23). Pay is null when the caller may not see it. */
export type StoreLink = {
  store_id: string;
  store_name: string;
  position: string;
  is_active: boolean;
  note: string | null;
  pay_visible: boolean;
  base_salary: number | null;
  hourly_rate: number | null;
  can_edit: boolean;
  updated_by_name: string | null;
  updated_at: string;
};
export type StoreLinks = { can_add: boolean; links: StoreLink[] };

export const storeLinkInput = z.object({
  employee_id: z.uuid(),
  store_id: z.uuid(),
  position: z.string().trim().min(1).max(100),
  base_salary: z.number().int().min(0).max(1_000_000_000),
  hourly_rate: z.number().int().min(0).max(10_000_000),
  is_active: z.boolean(),
  note: z.string().max(500),
  /** Day the new pay starts; empty = today (SQL 55). */
  effective_date: z.union([z.literal(""), z.iso.date()]).default(""),
});
