import { createServerFn } from "@tanstack/react-start";
import { attachSession } from "./v1.functions";
import {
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
