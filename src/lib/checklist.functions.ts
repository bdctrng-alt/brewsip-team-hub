import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { attachSession } from "./v1.functions";
import {
  actInput,
  backlogInput,
  dayInput,
  initiativeDecision,
  initiativeInput,
  initiativeListInput,
  reportInput,
} from "./checklist";

const load = () => import("./checklist.server");
// POST: opening the day also hands unfinished tasks over to the next shift.
export const getChecklistDay = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(dayInput)
  .handler(async ({ data }) => (await load()).readDay(data));
export const actOnTask = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(actInput)
  .handler(async ({ data }) => (await load()).act(data));
export const getTaskHistory = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ task: z.uuid() }))
  .handler(async ({ data }) => (await load()).readHistory(data.task));
export const getChecklistBacklog = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(backlogInput)
  .handler(async ({ data }) => (await load()).readBacklog(data));
export const getChecklistReport = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(reportInput)
  .handler(async ({ data }) => (await load()).readReport(data));
export const getInitiative = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(initiativeListInput)
  .handler(async ({ data }) => (await load()).readInitiative(data));
export const submitInitiative = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(initiativeInput)
  .handler(async ({ data }) => (await load()).submitInitiative(data));
export const decideInitiative = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(initiativeDecision)
  .handler(async ({ data }) => (await load()).decideInitiative(data));
