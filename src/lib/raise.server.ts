import { stagingCaller } from "./v1.server";
import type { z } from "zod";
import type { decideInput, proposeInput, RaiseCandidate, RaiseProposal } from "./raise";

async function caller() {
  const ctx = await stagingCaller();
  const c = await ctx.supabase.rpc("brewsip_raise_contract");
  if (c.error || c.data !== 5)
    throw new Error("Xét tăng lương đang khóa: Staging chưa có SQL 07 đã nghiệm thu.");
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
  if (!access.owner) throw new Error("Chỉ Owner được duyệt tăng lương.");
  const r = await supabase.rpc("brewsip_decide_raise", {
    _id: input.id,
    _approve: input.approve,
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
