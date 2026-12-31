import { createServerFn } from "@tanstack/react-start";
import { attachSession } from "./v1.functions";
import { z } from "zod";
import {
  advanceDecideInput,
  advanceListInput,
  advanceRequestInput,
  advanceSettingsInput,
  advanceStoreInput,
  holidayDaysInput,
  holidaySaveInput,
  mealDaysInput,
  myPayInput,
  payDecideInput,
  payMonthInput,
  payReopenInput,
  paySaveInput,
  paySettingsInput,
} from "./payroll";

const load = () => import("./payroll.server");
export const getPayrollMonth = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(payMonthInput)
  .handler(async ({ data }) => (await load()).readMonth(data));
export const getMealDays = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(mealDaysInput)
  .handler(async ({ data }) => (await load()).mealDays(data));
export const savePayroll = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(paySaveInput)
  .handler(async ({ data }) => (await load()).save(data));
export const decidePayroll = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(payDecideInput)
  .handler(async ({ data }) => (await load()).decide(data));
export const reopenPayroll = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(payReopenInput)
  .handler(async ({ data }) => (await load()).reopen(data));
export const getPayrollSettings = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .handler(async () => (await load()).readSettings());
export const savePayrollSettings = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(paySettingsInput)
  .handler(async ({ data }) => (await load()).saveSettings(data));
export const getMyPayslips = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .handler(async () => (await load()).myPayslips());
export const getMyPayMonth = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(myPayInput)
  .handler(async ({ data }) => (await load()).myPayMonth(data));
export const getMyAdvance = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(advanceStoreInput)
  .handler(async ({ data }) => (await load()).advanceMine(data));
export const requestAdvance = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(advanceRequestInput)
  .handler(async ({ data }) => (await load()).advanceRequest(data));
export const cancelAdvance = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(z.object({ id: z.uuid() }))
  .handler(async ({ data }) => (await load()).advanceCancel(data.id));
export const getAdvanceList = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(advanceListInput)
  .handler(async ({ data }) => (await load()).advanceList(data));
export const decideAdvance = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(advanceDecideInput)
  .handler(async ({ data }) => (await load()).advanceDecide(data));
export const saveAdvanceSettings = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(advanceSettingsInput)
  .handler(async ({ data }) => (await load()).advanceSettingsSave(data));
export const getHolidays = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .handler(async () => (await load()).holidays());
export const getHolidayDays = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(holidayDaysInput)
  .handler(async ({ data }) => (await load()).holidayDays(data));
export const saveHoliday = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(holidaySaveInput)
  .handler(async ({ data }) => (await load()).holidaySave(data));
export const removeHoliday = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(z.object({ id: z.uuid() }))
  .handler(async ({ data }) => (await load()).holidayRemove(data.id));
