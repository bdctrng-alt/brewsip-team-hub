import type { z } from "zod";
import { v1Caller } from "./v1.server";
import { fail } from "./db-error";
import type {
  approveManyInput,
  MyShiftBonus,
  myRevenueSaveInput,
  RevenueDue,
  RevenueSaved,
  ShiftRevenueDay,
  ShiftRevenueRange,
  shiftRevenueDayInput,
  shiftRevenueRangeInput,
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
  const r = await supabase.rpc("brewsip_shift_revenue_slot_save", {
    _store: input.store,
    _date: input.date,
    _slot: input.slot,
    _revenue: input.revenue,
  });
  fail(r.error, "Không lưu được doanh thu ca.");
  return { ok: true };
}
/** SQL 96b: Quản lý trở lên approve a waiting figure, with the number they checked. */
export async function approveRevenue(input: z.infer<typeof shiftRevenueSaveInput>) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_shift_revenue_approve", {
    _store: input.store,
    _date: input.date,
    _slot: input.slot,
    _revenue: input.revenue,
  });
  fail(r.error, "Không duyệt được doanh thu ca.");
  return { ok: true };
}
export async function readRange(input: z.infer<typeof shiftRevenueRangeInput>) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_shift_revenue_range", {
    _store: input.store,
    _from: input.from,
    _to: input.to,
  });
  fail(r.error, "Không tải được doanh thu theo tuần / tháng.");
  return r.data as ShiftRevenueRange;
}
export async function readMine(month: string) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_my_shift_bonus", { _month: month });
  if (r.error) throw new Error("Không tải được thưởng ca của bạn.");
  return (r.data ?? []) as MyShiftBonus[];
}
/** Trouble here never stands in the way of Ra ca: no answer = nothing asked. */
export async function readMyDue(leaving: boolean) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_my_revenue_due", { _leaving: leaving });
  if (r.error) console.error("revenue due:", r.error.message);
  return (r.error ? [] : (r.data ?? [])) as RevenueDue[];
}
export async function saveMine(input: z.infer<typeof myRevenueSaveInput>) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_my_revenue_save", {
    _store: input.store,
    _date: input.date,
    _slot: input.slot,
    _revenue: input.revenue,
  });
  fail(r.error, "Không gửi được doanh thu ca.");
  return r.data as RevenueSaved;
}
export async function approveMany(input: z.infer<typeof approveManyInput>) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_shift_revenue_approve_many", {
    _store: input.store,
    _rows: input.rows,
  });
  fail(r.error, "Không duyệt được doanh thu ca.");
  return { count: r.data as number };
}
export async function readMyWaiting(month: string) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_my_revenue_waiting", { _month: month });
  return r.error ? 0 : ((r.data as number) ?? 0);
}
