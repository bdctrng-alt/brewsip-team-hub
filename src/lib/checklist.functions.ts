import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { attachSession } from "./v1.functions";
import {
  actInput,
  backlogInput,
  crewInput,
  dayInput,
  initiativeInput,
  initiativeListInput,
  manyInput,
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
export const actOnMany = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(manyInput)
  .handler(async ({ data }) => (await load()).actMany(data));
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
export const saveCrew = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(crewInput)
  .handler(async ({ data }) => (await load()).saveCrew(data));
export const getInitiative = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(initiativeListInput)
  .handler(async ({ data }) => (await load()).readInitiative(data));
export const awardInitiative = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(initiativeInput)
  .handler(async ({ data }) => (await load()).awardInitiative(data));
export const revokeInitiative = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(z.object({ id: z.uuid() }))
  .handler(async ({ data }) => (await load()).revokeInitiative(data.id));
