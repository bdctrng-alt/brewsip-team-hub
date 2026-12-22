import type { z } from "zod";
import { v1Caller } from "./v1.server";
import { contractOf } from "./contract.server";
import type {
  actualInput,
  BonusHistoryRow,
  decisionInput,
  splitInput,
  StoreMonth,
  targetInput,
} from "./revenue";

async function caller() {
  const ctx = await v1Caller();
  const c = await contractOf(ctx, "brewsip_kpi_contract");
  if (c.error || c.data !== 8)
    throw new Error("KPI doanh thu đang khóa: ứng dụng đang được cập nhật. Báo Owner nếu kéo dài.");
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
    _submit: input.submit,
  });
  fail(r.error, "Không lưu được chỉ tiêu.");
  return { id: r.data as string };
}
export async function decideTarget(input: z.infer<typeof decisionInput>) {
  // The database checks Owner / delegated Operating Partner and blocks self-approval.
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_kpi_decide_target", {
    _id: input.id,
    _action: input.action,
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
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_kpi_decide_split", {
    _id: input.id,
    _action: input.action,
    _note: input.note,
  });
  fail(r.error, "Không lưu được quyết định.");
  return { ok: true };
}
export async function readMyBonusHistory() {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_my_bonus_history");
  fail(r.error, "Không tải được lịch sử thưởng.");
  return (r.data ?? []) as BonusHistoryRow[];
}
