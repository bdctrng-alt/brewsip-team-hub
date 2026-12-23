import { z } from "zod";
export const overviewInput = z.object({ month: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/) });
/** SQL 58: one store in one month, up to today. Pay excludes bonus, meals and advances. */
export type StoreLine = {
  store_id: string;
  store_name: string;
  staff: number;
  no_pay: number;
  hours: number;
  pay: number;
  late: number;
  violations: number;
  points: number;
  checklists: number;
  checklists_done: number;
};
export type StoreOverview = { month: string; up_to: string; stores: StoreLine[] };

const SUM = [
  "staff",
  "no_pay",
  "hours",
  "pay",
  "late",
  "violations",
  "points",
  "checklists",
  "checklists_done",
] as const;
export function overviewTotal(stores: StoreLine[]): StoreLine {
  const total = { store_id: "", store_name: "Tất cả cửa hàng" } as StoreLine;
  for (const k of SUM) total[k] = stores.reduce((n, s) => n + s[k], 0);
  return total;
}
