import type { z } from "zod";
import { v1Caller } from "./v1.server";
import { contractOf } from "./contract.server";
import { staffScores } from "./mykpi";
import type {
  BonusSettings,
  probationInput,
  settingsInput,
  sheetDecideInput,
  sheetReopenInput,
  sheetSaveInput,
  StoreBonus,
  timesheetInput,
} from "./bonus-sheet";
import { fail } from "./db-error";

async function caller() {
  const ctx = await v1Caller();
  const c = await contractOf(ctx, "brewsip_bonus_contract");
  if (c.error || c.data !== 15)
    throw new Error(
      "Bảng thưởng tháng đang khóa: ứng dụng đang được cập nhật. Báo Owner nếu kéo dài.",
    );
  return ctx;
}
export async function readMonth(input: { month: string; store?: string | undefined }) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_bonus_month", {
    _month: input.month,
    _store: input.store ?? null,
  });
  fail(r.error, "Không tải được bảng thưởng.");
  return (r.data ?? []) as StoreBonus[];
}
/** Points only, for the Nhân sự list. */
export async function readScores(input: { month: string; store?: string | undefined }) {
  return staffScores(await readMonth(input));
}
export async function saveTimesheet(input: z.infer<typeof timesheetInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_timesheet_save", {
    _store: input.store,
    _month: input.month,
    _rows: input.rows,
  });
  fail(r.error, "Không lưu được giờ làm.");
  return { ok: true };
}
export async function setProbation(input: z.infer<typeof probationInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_set_probation", {
    _employee: input.employee,
    _on: input.on,
  });
  fail(r.error, "Không lưu được.");
  return { ok: true };
}
export async function saveSheet(input: z.infer<typeof sheetSaveInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_bonus_sheet_save", {
    _store: input.store,
    _month: input.month,
    _submit: input.submit,
  });
  fail(r.error, "Không lưu được bảng thưởng.");
  return { id: r.data as string };
}
export async function decideSheet(input: z.infer<typeof sheetDecideInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_bonus_sheet_decide", {
    _id: input.id,
    _action: input.action,
    _note: input.note,
  });
  fail(r.error, "Không lưu được quyết định.");
  return { ok: true };
}
export async function reopenSheet(input: z.infer<typeof sheetReopenInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_bonus_sheet_reopen", {
    _id: input.id,
    _reason: input.reason,
  });
  fail(r.error, "Không mở lại được bảng thưởng.");
  return { ok: true };
}
export async function saveSettings(input: z.infer<typeof settingsInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_bonus_settings_save", { _s: input });
  fail(r.error, "Không lưu được cài đặt thưởng.");
  return { ok: true };
}
export async function readSettings() {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_bonus_settings", { _store: null });
  fail(r.error, "Không tải được cài đặt thưởng.");
  return (r.data ?? null) as BonusSettings | null;
}
