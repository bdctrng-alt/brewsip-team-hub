import { v1Caller } from "./v1.server";
import type { MyKpi } from "./mykpi";

export async function readMyKpi(month: string): Promise<MyKpi[]> {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_my_kpi_month", { _month: month });
  if (r.error) throw new Error("Không tải được điểm KPI của bạn.");
  return (r.data ?? []) as MyKpi[];
}
