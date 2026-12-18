import type { z } from "zod";
import { v1Caller } from "./v1.server";
import type {
  PayLine,
  PayMonth,
  PaySettings,
  payDecideInput,
  payMonthInput,
  payReopenInput,
  paySaveInput,
  paySettingsInput,
} from "./payroll";

export const PAYROLL_LOCKED = "Bảng lương đang khóa: cơ sở dữ liệu chưa có SQL 19.";

async function caller() {
  const ctx = await v1Caller();
  const c = await ctx.supabase.rpc("brewsip_payroll_contract");
  if (c.error || (c.data as number) < 19) throw new Error(PAYROLL_LOCKED);
  return ctx;
}
function fail(error: { message?: string } | null, message: string) {
  if (!error) return;
  // Database guards raise readable Vietnamese messages; keep them, never leak SQL details.
  const own = error.message && /[À-ỹ]/.test(error.message) ? error.message : "";
  throw new Error(own || message);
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
