import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { attachSession } from "./v1.functions";
import { storeRoleSchema } from "./admin";

export const getLoginStatus = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ ids: z.array(z.uuid()).max(200) }))
  .handler(async ({ data }) => (await import("./phone-login.server")).readLoginStatus(data.ids));
export const createPhoneLogin = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(z.object({ employee_id: z.uuid(), role: storeRoleSchema }))
  .handler(async ({ data }) => (await import("./phone-login.server")).createPhoneLogin(data));
export const resetLoginPassword = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(z.object({ employee_id: z.uuid() }))
  .handler(async ({ data }) => (await import("./phone-login.server")).resetLoginPassword(data));
