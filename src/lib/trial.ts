import { z } from "zod";
import { formatVnd } from "./raise";

// Lương thử việc (SQL 104, Owner 2026-12-29): the first buổi (days with paid hours) at 18.000 đ/giờ or at 80% of the
// person's own hourly pay. The database counts the buổi and goes back to the normal rate by itself.
export const TRIAL_SESSIONS = 10;
export const TRIAL_FIXED = 18_000;
export const TRIAL_PERCENT = 80;

export type TrialMode = "fixed" | "percent";
export type Trial = {
  sessions: number;
  mode: TrialMode;
  /** đồng per hour, or percent of the hourly pay. */
  amount: number;
  from_date: string | null;
  ended_on: string | null;
  /** Buổi worked so far, never more than `sessions`. */
  done: number;
  /** Last day at the trial rate; null while buổi are left. */
  last_day: string | null;
  active: boolean;
};

const values = z.object({
  sessions: z.number().int().min(1, "Số buổi từ 1 đến 60").max(60, "Số buổi từ 1 đến 60"),
  mode: z.enum(["fixed", "percent"]),
  amount: z.number().int().min(1, "Nhập mức lương thử việc").max(10_000_000),
});
const percentOk = (v: { mode: TrialMode; amount: number }) => v.mode === "fixed" || v.amount <= 100;
const percentText = "Phần trăm lương thử việc từ 1 đến 100";
export const trialValues = values.refine(percentOk, percentText);
export type TrialValues = z.infer<typeof trialValues>;
export const trialSaveInput = z.discriminatedUnion("action", [
  z.object({
    action: z.literal("set"),
    employee_id: z.uuid(),
    trial: trialValues,
    from_date: z.union([z.iso.date(), z.literal("")]),
  }),
  z.object({ action: z.enum(["end", "remove"]), employee_id: z.uuid() }),
]);

/** What an hour pays during the trial; null while the normal pay is not known. */
export function trialRate(v: { mode: TrialMode; amount: number }, hourly: number | null) {
  if (v.mode === "fixed") return v.amount;
  return hourly ? Math.round((hourly * v.amount) / 100) : null;
}
export function trialText(v: { mode: TrialMode; amount: number }, hourly: number | null) {
  const rate = trialRate(v, hourly);
  const perHour = rate === null ? "" : `${formatVnd(rate)}/giờ`;
  if (v.mode === "fixed") return perHour;
  return `${v.amount}% lương giờ${perHour ? ` (${perHour})` : ""}`;
}
