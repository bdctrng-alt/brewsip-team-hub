import type { z } from "zod";
import { v1Caller } from "./v1.server";
import { fail } from "./db-error";
import {
  NOT_STAFF,
  moneyOf,
  withoutPay,
  type OverviewLine,
  type StoreLine,
  type StoreOverview,
  type overviewInput,
} from "./overview";
import type { StoreBonus } from "./bonus-sheet";
import type { ShiftRevenueRange } from "./shift-revenue";
import { monthRange } from "./performance";

export async function readOverview(input: z.infer<typeof overviewInput>) {
  const { supabase, access } = await v1Caller();
  const { from, to } = monthRange(input.month);
  const [r, bonus, above, ...shifts] = await Promise.all([
    supabase.rpc("brewsip_store_overview", { _month: input.month }),
    supabase.rpc("brewsip_bonus_month", { _month: input.month, _store: null }),
    supabase.from("employees").select("store_id").eq("status", "active").in("position", NOT_STAFF),
    ...access.stores.map(async (s) => ({
      id: s.id,
      ...(await supabase.rpc("brewsip_shift_revenue_range", {
        _store: s.id,
        _from: from,
        _to: to,
      })),
    })),
  ]);
  fail(r.error ?? above.error, "Không tải được bảng so sánh cửa hàng.");
  const data = r.data as Omit<StoreOverview, "stores"> & { stores: StoreLine[] };
  const stores: OverviewLine[] = data.stores.map((s) => {
    const b = ((bonus.data ?? []) as StoreBonus[]).find((x) => x.store_id === s.store_id);
    const day = shifts.find((x) => x.id === s.store_id);
    const rows = (day?.data as ShiftRevenueRange | null | undefined)?.rows;
    const partners = (above.data ?? []).filter((e) => e.store_id === s.store_id).length;
    return { ...s, staff: s.staff - partners, money: b && rows ? moneyOf(b, rows) : null };
  });
  return { ...data, stores } satisfies StoreOverview;
}

/** Owner only: who has no salary yet, by name. */
export async function readNoPay() {
  const { supabase, access } = await v1Caller();
  if (!access.owner) return [];
  const [staff, pay, roles, owners] = await Promise.all([
    supabase
      .from("employees")
      .select("id,full_name,store_id,user_id,position")
      .eq("status", "active")
      .order("full_name"),
    supabase.from("employee_compensation").select("employee_id,base_salary,hourly_rate"),
    supabase.from("user_store_access").select("user_id,store_id,role"),
    supabase.from("user_roles").select("user_id").eq("role", "owner"),
  ]);
  fail(
    staff.error ?? pay.error ?? roles.error ?? owners.error,
    "Không tải được danh sách chưa nhập lương.",
  );
  const own = new Set((owners.data ?? []).map((o) => o.user_id as string));
  return withoutPay(
    (staff.data ?? []).filter((e) => !own.has(e.user_id)),
    pay.data ?? [],
    roles.data ?? [],
  );
}
