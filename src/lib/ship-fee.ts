import { z } from "zod";
import { monthSchema } from "./revenue";

/**
 * SQL 114, Owner 2026-12-31: whoever leaves an item out, owns up and has it shipped to the customer
 * loses no points and keeps the shift bonus; the shipping cost comes off that month's bonus, at most
 * this much each time. Never off the pay, never carried over to another month.
 */
export const SHIP_CAP = 20_000;
/** The first day it counts. */
export const SHIP_FROM = "2027-01-01";
export const shipCut = (fee: number) => Math.min(fee, SHIP_CAP);

export const shipFeesInput = z.object({ month: monthSchema, store: z.uuid().optional() });
export const shipFeeInput = z.object({
  store: z.uuid(),
  employee: z.uuid(),
  date: z.iso.date(),
  fee: z.number().int().min(1000, "Tiền ship ít nhất 1.000đ").max(1_000_000),
  note: z.string().trim().max(1000),
});
export type ShipFeeInput = z.infer<typeof shipFeeInput>;
export type ShipFee = {
  id: string;
  store_id: string;
  store_name: string;
  employee_id: string;
  name: string;
  date: string;
  fee: number;
  /** What comes off the bonus: the cost, at most the cap of that day. */
  cut: number;
  note: string;
  by_name: string | null;
  mine: boolean;
  can_remove: boolean;
};
