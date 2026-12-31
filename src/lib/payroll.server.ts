import type { z } from "zod";
import { v1Caller } from "./v1.server";
import { contractOf } from "./contract.server";
import type {
  AdvanceMine,
  Advance,
  advanceDecideInput,
  advanceListInput,
  advanceRequestInput,
  advanceSettingsInput,
  advanceStoreInput,
  Holiday,
  HolidayDay,
  holidayDaysInput,
  holidaySaveInput,
  MealDay,
  mealDaysInput,
  MyStorePay,
  myPayInput,
  PayLine,
  PayMonth,
  PaySettings,
  payDecideInput,
  payMonthInput,
  payReopenInput,
  paySaveInput,
  paySettingsInput,
} from "./payroll";
import { fail } from "./db-error";

export const PAYROLL_LOCKED =
  "Bảng lương đang khóa: ứng dụng đang được cập nhật. Báo Owner nếu kéo dài.";

async function caller() {
  const ctx = await v1Caller();
  const c = await contractOf(ctx, "brewsip_payroll_contract");
  if (c.error || (c.data as number) < 19) throw new Error(PAYROLL_LOCKED);
  return ctx;
}
export async function readMonth(input: z.infer<typeof payMonthInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_payroll_month", {
    _store: input.store,
    _month: input.month,
  });
  fail(r.error, "Không tải được bảng lương.");
  return r.data as PayMonth;
}
export async function mealDays(input: z.infer<typeof mealDaysInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_payroll_meals", {
    _store: input.store,
    _month: input.month,
    _employee: input.employee,
  });
  fail(r.error, "Không tải được các ngày có phụ cấp ăn.");
  return r.data as MealDay[];
}
export async function save(input: z.infer<typeof paySaveInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_payroll_save", {
    _store: input.store,
    _month: input.month,
    _adjust: input.adjust,
    _submit: input.submit,
  });
  fail(r.error, "Không lưu được bảng lương.");
  return { id: r.data as string };
}
export async function decide(input: z.infer<typeof payDecideInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_payroll_decide", {
    _id: input.id,
    _action: input.action,
    _note: input.note,
  });
  fail(r.error, "Không duyệt được bảng lương.");
  return { ok: true };
}
export async function reopen(input: z.infer<typeof payReopenInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_payroll_reopen", { _id: input.id, _reason: input.reason });
  fail(r.error, "Không mở lại được bảng lương.");
  return { ok: true };
}
export async function readSettings() {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_payroll_settings");
  fail(r.error, "Không tải được cài đặt lương.");
  return r.data as PaySettings & { can_edit: boolean };
}
export async function saveSettings(input: z.infer<typeof paySettingsInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_payroll_settings_save", {
    _meal: input.meal_allowance,
    _min_hours: input.meal_min_hours,
    _ot: input.ot_multiplier,
  });
  fail(r.error, "Không lưu được cài đặt lương.");
  return { ok: true };
}
export async function myPayslips() {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_my_payslips");
  fail(r.error, "Không tải được phiếu lương.");
  return (r.data ?? []) as PayLine[];
}

export async function myPayMonth(input: z.infer<typeof myPayInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_my_pay_month", { _month: input.month });
  fail(r.error, "Không tải được lương của bạn.");
  return (r.data ?? []) as MyStorePay[];
}

const ADVANCE_LOCKED = "Ứng lương đang khóa: ứng dụng đang được cập nhật. Báo Owner nếu kéo dài.";
async function advanceCaller() {
  const ctx = await v1Caller();
  const c = await contractOf(ctx, "brewsip_payroll_contract");
  if (c.error || (c.data as number) < 20) throw new Error(ADVANCE_LOCKED);
  return ctx;
}
export async function advanceMine(input: z.infer<typeof advanceStoreInput>) {
  const { supabase } = await advanceCaller();
  const r = await supabase.rpc("brewsip_advance_mine", { _store: input.store });
  fail(r.error, "Không tải được ứng lương.");
  return r.data as AdvanceMine;
}
export async function advanceRequest(input: z.infer<typeof advanceRequestInput>) {
  const { supabase } = await advanceCaller();
  const r = await supabase.rpc("brewsip_advance_request", {
    _store: input.store,
    _amount: input.amount,
    _reason: input.reason,
  });
  fail(r.error, "Không gửi được yêu cầu ứng lương.");
  return { id: r.data as string };
}
export async function advanceCancel(id: string) {
  const { supabase } = await advanceCaller();
  const r = await supabase.rpc("brewsip_advance_cancel", { _id: id });
  fail(r.error, "Không hủy được yêu cầu.");
  return { ok: true };
}
export async function advanceList(input: z.infer<typeof advanceListInput>) {
  const { supabase } = await advanceCaller();
  const r = await supabase.rpc("brewsip_advance_list", {
    _store: input.store,
    _month: input.month,
  });
  fail(r.error, "Không tải được yêu cầu ứng lương.");
  return r.data as { can_decide: boolean; requests: Advance[] };
}
export async function advanceDecide(input: z.infer<typeof advanceDecideInput>) {
  const { supabase } = await advanceCaller();
  const r = await supabase.rpc("brewsip_advance_decide", {
    _id: input.id,
    _approve: input.approve,
    _note: input.note,
  });
  fail(r.error, "Không duyệt được yêu cầu ứng lương.");
  return { ok: true };
}
export async function advanceSettingsSave(input: z.infer<typeof advanceSettingsInput>) {
  const { supabase } = await advanceCaller();
  const r = await supabase.rpc("brewsip_advance_settings_save", {
    _percent: input.percent,
    _from_day: input.from_day,
    _per_month: input.per_month,
  });
  fail(r.error, "Không lưu được cài đặt ứng lương.");
  return { ok: true };
}

/** The Owner's holidays; null for everybody else, and while SQL 106 is missing. */
export async function holidays() {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_holidays");
  if (r.error?.code === "PGRST202") return null;
  fail(r.error, "Không tải được ngày lễ.");
  return r.data as Holiday[] | null;
}
/** Holidays at the person's own stores, for everybody; none while SQL 113 is missing. */
export async function holidayDays(input: z.infer<typeof holidayDaysInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_holiday_days", { _from: input.from, _to: input.to });
  if (r.error?.code === "PGRST202") return [];
  fail(r.error, "Không tải được ngày lễ.");
  return (r.data ?? []) as HolidayDay[];
}
export async function holidaySave(input: z.infer<typeof holidaySaveInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_holiday_save", {
    _stores: input.stores,
    _day: input.day,
    _multiplier: input.multiplier,
  });
  fail(r.error, "Không lưu được ngày lễ.");
  return { ok: true };
}
export async function holidayRemove(id: string) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_holiday_remove", { _id: id });
  fail(r.error, "Không bỏ được ngày lễ.");
  return { ok: true };
}
