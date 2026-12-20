import { v1Caller } from "./v1.server";
import type { MyKpi } from "./mykpi";

/** Empty when the database does not have SQL 46 yet, so Tổng quan keeps working. */
export async function readMyKpi(month: string): Promise<MyKpi[]> {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_my_kpi_month", { _month: month });
  if (r.error) return [];
  return (r.data ?? []) as MyKpi[];
}
