import type { z } from "zod";
import { v1Caller } from "./v1.server";
import { fail } from "./db-error";
import type { ShipFee, ShipFeeInput, shipFeesInput } from "./ship-fee";

export async function readShipFees(input: z.infer<typeof shipFeesInput>) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_ship_fees", {
    _month: input.month,
    _store: input.store ?? null,
  });
  fail(r.error, "Không tải được các lần ship bù.");
  return (r.data ?? []) as ShipFee[];
}
export async function writeShipFee(input: ShipFeeInput) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_ship_fee_save", {
    _store: input.store,
    _employee: input.employee,
    _date: input.date,
    _fee: input.fee,
    _note: input.note,
  });
  fail(r.error, "Không ghi được tiền ship.");
  return { id: r.data as string };
}
export async function dropShipFee(id: string) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_ship_fee_remove", { _id: id });
  fail(r.error, "Không xóa được.");
  return { ok: true };
}
