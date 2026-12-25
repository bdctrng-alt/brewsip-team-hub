import type { z } from "zod";
import { v1Caller } from "./v1.server";
import { contractOf } from "./contract.server";
import type {
  MyShift,
  ScheduleWeek,
  myShiftsInput,
  publishInput,
  registrationInput,
  rowOrderInput,
  scheduleInput,
  seenInput,
  shiftTypeInput,
  weekInput,
} from "./schedule";
import type { SchedulePlan, needsInput } from "./staffing";
import { fail } from "./db-error";

export const SCHEDULE_LOCKED =
  "Lịch làm đang khóa: ứng dụng đang được cập nhật. Báo Owner nếu kéo dài.";

async function caller() {
  const ctx = await v1Caller();
  const c = await contractOf(ctx, "brewsip_schedule_contract");
  if (c.error || (c.data as number) < 16) throw new Error(SCHEDULE_LOCKED);
  return ctx;
}
export async function readWeek(input: z.infer<typeof weekInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_schedule_week", { _store: input.store, _week: input.week });
  fail(r.error, "Không tải được lịch làm.");
  return r.data as ScheduleWeek;
}
export async function saveRegistration(input: z.infer<typeof registrationInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_registration_save", {
    _store: input.store,
    _week: input.week,
    _employee: input.employee,
    _items: input.items,
  });
  fail(r.error, "Không lưu được đăng ký ca.");
  return { ok: true };
}
export async function saveSchedule(input: z.infer<typeof scheduleInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_schedule_save_checked", {
    _store: input.store,
    _week: input.week,
    _items: input.items,
    _expected: input.expected,
  });
  fail(r.error, "Không lưu được lịch.");
  return { ok: true };
}
export async function publish(input: z.infer<typeof publishInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_schedule_publish", {
    _store: input.store,
    _week: input.week,
    _publish: input.publish,
  });
  fail(r.error, "Không công bố được lịch.");
  return { ok: true };
}
export async function saveShiftType(input: z.infer<typeof shiftTypeInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_shift_type_save", {
    _id: input.id,
    _store: input.store,
    _name: input.name,
    _start: input.start,
    _end: input.end,
    _sort: input.sort,
    _active: input.active,
  });
  fail(r.error, "Không lưu được khung ca.");
  return { id: r.data as string };
}
export async function readMyShifts(input: z.infer<typeof myShiftsInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_my_shifts", { _from: input.from, _to: input.to });
  fail(r.error, "Không tải được lịch của bạn.");
  return (r.data ?? []) as MyShift[];
}
export async function markSeen(input: z.infer<typeof seenInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_shift_seen", { _ids: input.ids });
  fail(r.error, "Không lưu được.");
  return { count: (r.data ?? 0) as number };
}
export async function saveRowOrder(input: z.infer<typeof rowOrderInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_schedule_order_save", {
    _store: input.store,
    _ids: input.ids,
  });
  fail(r.error, "Không lưu được thứ tự nhân viên.");
  return { ok: true };
}
export async function readPlan(input: z.infer<typeof weekInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_schedule_plan", { _store: input.store, _week: input.week });
  fail(r.error, "Không tải được số người cần.");
  return r.data as SchedulePlan;
}
export async function saveNeeds(input: z.infer<typeof needsInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_staffing_save", {
    _store: input.store,
    _items: input.items,
  });
  fail(r.error, "Không lưu được số người cần.");
  return { ok: true };
}
