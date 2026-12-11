import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { attachSession } from "./v1.functions";
import { actualInput, decisionInput, monthSchema, splitInput, targetInput } from "./revenue";

export const getRevenueMonth = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ month: monthSchema, store: z.uuid().optional() }))
  .handler(async ({ data }) => (await import("./revenue.server")).readMonth(data));
export const setRevenueTarget = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(targetInput)
  .handler(async ({ data }) => (await import("./revenue.server")).setTarget(data));
export const decideRevenueTarget = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(decisionInput)
  .handler(async ({ data }) => (await import("./revenue.server")).decideTarget(data));
export const setRevenueActual = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(actualInput)
  .handler(async ({ data }) => (await import("./revenue.server")).setActual(data));
export const saveBonusSplit = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(splitInput)
  .handler(async ({ data }) => (await import("./revenue.server")).saveSplit(data));
export const decideBonusSplit = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(decisionInput)
  .handler(async ({ data }) => (await import("./revenue.server")).decideSplit(data));
export const getMyBonusHistory = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .handler(async () => (await import("./revenue.server")).readMyBonusHistory());
