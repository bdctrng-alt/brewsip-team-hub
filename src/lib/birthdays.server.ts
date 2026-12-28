import { v1Caller } from "./v1.server";
import type { Birthday } from "./birthdays";

export async function readBirthdaysToday(): Promise<Birthday[]> {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_birthdays_today");
  if (r.error) throw new Error("Không tải được sinh nhật hôm nay.");
  return (r.data ?? []) as Birthday[];
}
