import { v1Caller } from "./v1.server";
import { contractOf } from "./contract.server";
import type { z } from "zod";
import type { addInput, RaiseSettings, RaiseSuggestions } from "./raise-suggest";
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
import type { TrialValues, trialSaveInput } from "./trial";
import { fail } from "./db-error";

async function caller() {
  const ctx = await v1Caller();
  const c = await contractOf(ctx, "brewsip_raise_contract");
  if (c.error || c.data !== 6)
    throw new Error(
      "Xét tăng lương đang khóa: ứng dụng đang được cập nhật. Báo Owner nếu kéo dài.",
    );
  return ctx;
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
export async function setCompensation(
  input: z.infer<typeof compensationInput> & { trial?: TrialValues | undefined },
) {
  const { supabase } = await caller();
  const pay = {
    _employee: input.employee_id,
    _base: input.base_salary,
    _hourly: input.hourly_rate,
    _effective: input.effective_date || null,
    _note: input.note,
  };
  // First salary of someone on trial: both are saved, or neither.
  const r = input.trial
    ? await supabase.rpc("brewsip_first_pay_with_trial", {
        ...pay,
        _sessions: input.trial.sessions,
        _mode: input.trial.mode,
        _amount: input.trial.amount,
      })
    : await supabase.rpc("brewsip_set_compensation", pay);
  fail(r.error, "Không lưu được lương.");
  return { ok: true };
}
export async function setTrial(input: z.infer<typeof trialSaveInput>) {
  const { supabase } = await caller();
  const set = input.action === "set" ? input : null;
  const r = await supabase.rpc("brewsip_trial_save", {
    _employee: input.employee_id,
    _action: input.action,
    _sessions: set?.trial.sessions ?? null,
    _mode: set?.trial.mode ?? null,
    _amount: set?.trial.amount ?? null,
    _from: set?.from_date || null,
  });
  fail(r.error, "Không lưu được lương thử việc.");
  return { ok: true };
}
/** Labels, numbers and thresholds; the database returns only people the caller may propose for. */
export async function readSuggestions(input: { store?: string | undefined }) {
  const { supabase } = await caller();
  const load = async (store: string | null) => {
    const r = await supabase.rpc("brewsip_raise_suggestions", { _store: store });
    fail(r.error, "Không tải được gợi ý tăng lương.");
    return (r.data ?? null) as RaiseSuggestions | null;
  };
  if (input.store) return load(input.store);
  // Seven months of scores per person: one store per request, so many stores never reach the time limit.
  const s = await supabase.from("stores").select("id").eq("is_active", true);
  fail(s.error, "Không tải được gợi ý tăng lương.");
  const ids = (s.data ?? []).map((x) => x.id as string);
  const parts: (RaiseSuggestions | null)[] = [];
  for (let i = 0; i < ids.length; i += 4)
    parts.push(...(await Promise.all(ids.slice(i, i + 4).map(load))));
  return parts.reduce(
    (all, p) => (p ? { settings: p.settings, people: { ...all?.people, ...p.people } } : all),
    null,
  );
}
export async function saveSettings(input: RaiseSettings) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_raise_settings_save", { _s: input });
  fail(r.error, "Không lưu được cài đặt xét tăng lương.");
  return { ok: true };
}
/** Proposes an increase without knowing the current pay; the database adds it. */
export async function proposeAdd(input: z.infer<typeof addInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_propose_raise_add", {
    _employee: input.employee_id,
    _id: input.id,
    _hourly_add: input.hourly_add,
    _base_pct: input.base_pct,
    _reason: input.reason,
  });
  fail(r.error, "Không gửi được đề xuất; kiểm tra quyền và đề xuất đang chờ.");
  return { id: r.data as string };
}
