import type { z } from "zod";
import { v1Caller } from "./v1.server";
import { contractOf } from "./contract.server";
import type { StoreLinks, storeLinkInput } from "./multistore";

async function caller() {
  const ctx = await v1Caller();
  const c = await contractOf(ctx, "brewsip_multistore_contract");
  if (c.error || c.data !== 23)
    throw new Error(
      "Làm thêm ở cửa hàng khác chưa bật: ứng dụng đang được cập nhật. Báo Owner nếu kéo dài.",
    );
  return ctx;
}
function fail(error: { message?: string } | null, message: string) {
  if (!error) return;
  const own = error.message && /[À-ỹ]/.test(error.message) ? error.message : "";
  throw new Error(own || message);
}
export async function readStoreLinks(employeeId: string) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_store_links", { _employee: employeeId });
  fail(r.error, "Không tải được cửa hàng làm thêm.");
  return r.data as unknown as StoreLinks;
}
export async function writeStoreLink(input: z.infer<typeof storeLinkInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_store_link_save_from", {
    _employee: input.employee_id,
    _store: input.store_id,
    _position: input.position,
    _base: input.base_salary,
    _hourly: input.hourly_rate,
    _active: input.is_active,
    _note: input.note,
    _effective: input.effective_date || null,
  });
  fail(r.error, "Không lưu được cửa hàng làm thêm.");
  return { ok: true };
}
