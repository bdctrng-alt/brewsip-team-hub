import { v1Caller } from "./v1.server";
import type { z } from "zod";
import {
  canDecideRaise,
  type Compensation,
  type compensationInput,
  type decideInput,
  type proposeInput,
  type RaiseCandidate,
  type RaiseProposal,
  type resubmitInput,
} from "./raise";

async function caller() {
  const ctx = await v1Caller();
  const c = await ctx.supabase.rpc("brewsip_raise_contract");
  if (c.error || c.data !== 6)
    throw new Error("Xét tăng lương đang khóa: cơ sở dữ liệu chưa có SQL 14 đã nghiệm thu.");
  return ctx;
}
function fail(error: { message?: string } | null, message: string) {
  if (!error) return;
  // Database guards raise readable Vietnamese messages; keep them, never leak SQL details.
  const own = error.message && /[À-ỹ]/.test(error.message) ? error.message : "";
  throw new Error(own || message);
}
export async function readCandidates(input: { store?: string | undefined }) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_raise_candidates", { _store: input.store ?? null });
  fail(r.error, "Không tải được danh sách nhân viên để xét.");
  return (r.data ?? []) as RaiseCandidate[];
}
export async function readProposals(input: {
  store?: string | undefined;
  status?: string | undefined;
  page: number;
}) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_raise_proposals", {
    _store: input.store ?? null,
    _status: input.status ?? null,
    _page: input.page,
  });
  fail(r.error, "Không tải được các đề xuất tăng lương.");
  const rows = (r.data ?? []) as RaiseProposal[];
  return { proposals: rows, count: Number(rows[0]?.total ?? 0) };
}
export async function propose(input: z.infer<typeof proposeInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_propose_raise", {
    _employee: input.employee_id,
    _base: input.proposed_base_salary,
    _hourly: input.proposed_hourly_rate,
    _reason: input.reason,
  });
  fail(r.error, "Không gửi được đề xuất; kiểm tra quyền và đề xuất đang chờ.");
  return { id: r.data as string };
}
export async function decide(input: z.infer<typeof decideInput>) {
  const { supabase, access } = await caller();
  if (!canDecideRaise(access))
    throw new Error("Chỉ Owner hoặc Partner của cửa hàng được duyệt tăng lương.");
  const r = await supabase.rpc("brewsip_decide_raise", {
    _id: input.id,
    _action: input.action,
    _note: input.note,
    _effective: input.effective_date || null,
  });
  fail(r.error, "Không lưu được quyết định.");
  return { ok: true };
}
export async function cancel(id: string) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_cancel_raise", { _id: id });
  fail(r.error, "Không hủy được đề xuất.");
  return { ok: true };
}
export async function resubmit(input: z.infer<typeof resubmitInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_resubmit_raise", {
    _id: input.id,
    _base: input.proposed_base_salary,
    _hourly: input.proposed_hourly_rate,
    _reason: input.reason,
  });
  fail(r.error, "Không gửi lại được đề xuất.");
  return { ok: true };
}
/** Current pay + history; null when the caller may not see this person's pay (database decides). */
export async function readCompensation(employeeId: string) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_compensation", { _employee: employeeId });
  fail(r.error, "Không tải được thông tin lương.");
  return (r.data ?? null) as Compensation;
}
export async function setCompensation(input: z.infer<typeof compensationInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_set_compensation", {
    _employee: input.employee_id,
    _base: input.base_salary,
    _hourly: input.hourly_rate,
    _effective: input.effective_date || null,
    _note: input.note,
  });
  fail(r.error, "Không lưu được lương.");
  return { ok: true };
}
