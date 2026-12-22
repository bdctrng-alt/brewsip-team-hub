import type { z } from "zod";
import { v1Caller } from "./v1.server";
import { contractOf } from "./contract.server";
import type { rehireInput, StatusEvents } from "./rehire";

async function caller() {
  const ctx = await v1Caller();
  const c = await contractOf(ctx, "brewsip_rehire_contract");
  if (c.error || c.data !== 25)
    throw new Error(
      "Chức năng cho quay lại làm chưa bật: ứng dụng đang được cập nhật. Báo Owner nếu kéo dài.",
    );
  return ctx;
}
function fail(error: { message?: string } | null, message: string) {
  if (!error) return;
  const own = error.message && /[À-ỹ]/.test(error.message) ? error.message : "";
  throw new Error(own || message);
}
export async function readStatusEvents(employeeId: string) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_employee_status_events", { _employee: employeeId });
  fail(r.error, "Không tải được lịch sử nghỉ việc.");
  return r.data as unknown as StatusEvents;
}
export async function rehire(input: z.infer<typeof rehireInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_employee_rehire", {
    _employee: input.employee_id,
    _return_date: input.return_date,
    _reason: input.reason,
  });
  fail(r.error, "Không cho quay lại làm được.");
  return { ok: true };
}
