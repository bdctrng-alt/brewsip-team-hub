import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { attachSession } from "./v1.functions";
import {
  approveManyInput,
  myRevenueSaveInput,
  shiftRevenueDayInput,
  shiftRevenueRangeInput,
  shiftRevenueSaveInput,
} from "./shift-revenue";

const load = () => import("./shift-revenue.server");
export const getShiftRevenueDay = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(shiftRevenueDayInput)
  .handler(async ({ data }) => (await load()).readDay(data));
export const saveShiftRevenue = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(shiftRevenueSaveInput)
  .handler(async ({ data }) => (await load()).saveRevenue(data));
export const approveShiftRevenue = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(shiftRevenueSaveInput)
  .handler(async ({ data }) => (await load()).approveRevenue(data));
export const getShiftRevenueRange = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(shiftRevenueRangeInput)
  .handler(async ({ data }) => (await load()).readRange(data));
export const getMyShiftBonus = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ month: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/) }))
  .handler(async ({ data }) => (await load()).readMine(data.month));
/** SQL 112: Nhân viên at the end of Ca sáng / Ca chiều / Ca tối. */
export const getMyRevenueDue = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ leaving: z.boolean() }))
  .handler(async ({ data }) => (await load()).readMyDue(data.leaving));
export const saveMyRevenue = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(myRevenueSaveInput)
  .handler(async ({ data }) => (await load()).saveMine(data));
export const approveManyRevenue = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(approveManyInput)
  .handler(async ({ data }) => (await load()).approveMany(data));
export const getMyRevenueWaiting = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ month: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/) }))
  .handler(async ({ data }) => (await load()).readMyWaiting(data.month));
