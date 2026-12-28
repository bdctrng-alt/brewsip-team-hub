import type { z } from "zod";
import { v1Caller } from "./v1.server";
import { fail } from "./db-error";
import type {
  MyShiftBonus,
  ShiftRevenueDay,
  shiftRevenueDayInput,
  shiftRevenueSaveInput,
} from "./shift-revenue";

export async function readDay(input: z.infer<typeof shiftRevenueDayInput>) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_shift_revenue_day", {
    _store: input.store,
    _date: input.date,
  });
  fail(r.error, "Không tải được doanh thu ca.");
  return r.data as ShiftRevenueDay;
}
export async function saveRevenue(input: z.infer<typeof shiftRevenueSaveInput>) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_shift_revenue_save", {
    _run: input.run,
    _revenue: input.revenue,
  });
  fail(r.error, "Không lưu được doanh thu ca.");
  return { ok: true };
}
export async function readMine(month: string) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_my_shift_bonus", { _month: month });
  if (r.error) throw new Error("Không tải được thưởng ca của bạn.");
  return (r.data ?? []) as MyShiftBonus[];
}
