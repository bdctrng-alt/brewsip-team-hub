import type { z } from "zod";
import { v1Caller } from "./v1.server";
import { fail } from "./db-error";
import type { MistakeInput, MistakesData, mistakesInput } from "./customer-mistake";

export async function readMistakes(input: z.infer<typeof mistakesInput>) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_customer_mistakes", {
    _store: input.store,
    _month: input.month,
  });
  fail(r.error, "Không tải được danh sách lỗi với khách.");
  return r.data as MistakesData;
}
export async function writeMistake(input: MistakeInput) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_customer_mistake_save", {
    _store: input.store,
    _employee: input.employee,
    _date: input.date,
    _slot: input.slot,
    _kind: input.kind,
    _found_by: input.found_by,
    _note: input.note,
  });
  fail(r.error, "Không ghi được lỗi.");
  return { id: r.data as string };
}
export async function dropMistake(id: string) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_customer_mistake_remove", { _id: id });
  fail(r.error, "Không xóa được.");
  return { ok: true };
}
