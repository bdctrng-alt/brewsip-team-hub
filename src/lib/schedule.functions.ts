import { createServerFn } from "@tanstack/react-start";
import { attachSession } from "./v1.functions";
import {
  myShiftsInput,
  publishInput,
  registrationInput,
  rowOrderInput,
  scheduleInput,
  seenInput,
  shiftTypeInput,
  weekInput,
} from "./schedule";
import { needsInput } from "./staffing";

const load = () => import("./schedule.server");
export const getScheduleWeek = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(weekInput)
  .handler(async ({ data }) => (await load()).readWeek(data));
export const saveRegistration = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(registrationInput)
  .handler(async ({ data }) => (await load()).saveRegistration(data));
export const saveSchedule = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(scheduleInput)
  .handler(async ({ data }) => (await load()).saveSchedule(data));
export const publishSchedule = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(publishInput)
  .handler(async ({ data }) => (await load()).publish(data));
export const saveShiftType = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(shiftTypeInput)
  .handler(async ({ data }) => (await load()).saveShiftType(data));
export const getMyShifts = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(myShiftsInput)
  .handler(async ({ data }) => (await load()).readMyShifts(data));
export const markShiftsSeen = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(seenInput)
  .handler(async ({ data }) => (await load()).markSeen(data));
export const saveRowOrder = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(rowOrderInput)
  .handler(async ({ data }) => (await load()).saveRowOrder(data));
export const getSchedulePlan = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(weekInput)
  .handler(async ({ data }) => (await load()).readPlan(data));
export const saveStaffingNeeds = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(needsInput)
  .handler(async ({ data }) => (await load()).saveNeeds(data));
