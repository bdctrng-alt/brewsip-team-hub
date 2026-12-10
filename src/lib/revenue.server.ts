import type { z } from "zod";
import { v1Caller } from "./v1.server";
import type { actualInput, decisionInput, splitInput, StoreMonth, targetInput } from "./revenue";

async function caller() {
  const ctx = await v1Caller();
  const c = await ctx.supabase.rpc("brewsip_kpi_contract");
  if (c.error || c.data !== 6)
    throw new Error("KPI doanh thu đang khóa: cơ sở dữ liệu chưa có SQL 09 đã nghiệm thu.");
  return ctx;
}
function fail(error: { message?: string } | null, message: string) {
  if (!error) return;
  // Database guards raise readable Vietnamese messages; keep them, never leak SQL details.
  const own = error.message && /[À-ỹ]/.test(error.message) ? error.message : "";
  throw new Error(own || message);
}
export async function readMonth(input: { month: string; store?: string | undefined }) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_kpi_month", {
    _month: input.month,
    _store: input.store ?? null,
  });
  fail(r.error, "Không tải được KPI doanh thu.");
  return (r.data ?? []) as StoreMonth[];
}
export async function setTarget(input: z.infer<typeof targetInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_kpi_set_target", {
    _store: input.store,
    _month: input.month,
    _target: input.target,
    _tiers: input.tiers,
  });
  fail(r.error, "Không lưu được chỉ tiêu.");
  return { id: r.data as string };
}
export async function decideTarget(input: z.infer<typeof decisionInput>) {
  const { supabase, access } = await caller();
  if (!access.owner) throw new Error("Chỉ Owner được duyệt chỉ tiêu.");
  const r = await supabase.rpc("brewsip_kpi_decide_target", {
    _id: input.id,
    _approve: input.approve,
    _note: input.note,
  });
  fail(r.error, "Không lưu được quyết định.");
  return { ok: true };
}
export async function setActual(input: z.infer<typeof actualInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_kpi_set_actual", { _id: input.id, _actual: input.actual });
  fail(r.error, "Không lưu được doanh thu thực tế.");
  return { ok: true };
}
export async function saveSplit(input: z.infer<typeof splitInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_kpi_save_split", {
    _id: input.id,
    _shares: input.shares,
    _submit: input.submit,
  });
  fail(r.error, "Không lưu được bảng chia thưởng.");
  return { ok: true };
}
export async function decideSplit(input: z.infer<typeof decisionInput>) {
  const { supabase, access } = await caller();
  if (!access.owner) throw new Error("Chỉ Owner được duyệt chia thưởng.");
  const r = await supabase.rpc("brewsip_kpi_decide_split", {
    _id: input.id,
    _approve: input.approve,
    _note: input.note,
  });
  fail(r.error, "Không lưu được quyết định.");
  return { ok: true };
}
