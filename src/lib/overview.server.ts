import type { z } from "zod";
import { v1Caller } from "./v1.server";
import { fail } from "./db-error";
import type { StoreOverview, overviewInput } from "./overview";

export async function readOverview(input: z.infer<typeof overviewInput>) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_store_overview", { _month: input.month });
  fail(r.error, "Không tải được bảng so sánh cửa hàng.");
  return r.data as StoreOverview;
}
