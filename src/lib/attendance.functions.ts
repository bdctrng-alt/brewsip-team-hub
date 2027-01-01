import { createServerFn } from "@tanstack/react-start";
import { attachSession } from "./v1.functions";
import {
  dayInput,
  rangeInput,
  fixInput,
  kioskCreateInput,
  kioskTokenInput,
  leaveInput,
  noShowInput,
  monthSummaryInput,
  myAttendanceInput,
  onShiftInput,
  lateLevelInput,
  earlyInput,
  otInput,
  approveHoursInput,
  voidPunchInput,
  approveHoursManyInput,
  otNoteInput,
  punchInput,
  scanInput,
  openScanInput,
} from "./attendance";
import { z } from "zod";

const load = () => import("./attendance.server");
export const scanAttendance = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(scanInput)
  .handler(async ({ data }) => (await load()).scan(data));
/** No session on purpose: called before the login page. */
export const openScan = createServerFn({ method: "POST" })
  .inputValidator(openScanInput)
  .handler(async ({ data }) => (await load()).openScan(data));
export const punchAttendance = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(punchInput)
  .handler(async ({ data }) => (await load()).punch(data));
export const getAttendanceDay = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(dayInput)
  .handler(async ({ data }) => (await load()).readDay(data));
export const getAttendanceRange = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(rangeInput)
  .handler(async ({ data }) => (await load()).readRange(data));
export const approveHoursMany = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(approveHoursManyInput)
  .handler(async ({ data }) => (await load()).approveHoursMany(data));
export const approveHours = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(approveHoursInput)
  .handler(async ({ data }) => (await load()).approveHours(data));
export const voidPunch = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(voidPunchInput)
  .handler(async ({ data }) => (await load()).voidPunch(data));
export const fixAttendance = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(fixInput)
  .handler(async ({ data }) => (await load()).fix(data));
export const getMyAttendance = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(myAttendanceInput)
  .handler(async ({ data }) => (await load()).readMine(data));
export const listKiosks = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .handler(async () => (await load()).listKiosks());
export const createKiosk = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(kioskCreateInput)
  .handler(async ({ data }) => (await load()).createKiosk(data));
export const revokeKiosk = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(z.object({ id: z.uuid() }))
  .handler(async ({ data }) => (await load()).revokeKiosk(data.id));
export const unbindKiosk = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(z.object({ id: z.uuid() }))
  .handler(async ({ data }) => (await load()).unbindKiosk(data.id));
// The counter screen has no login: no session middleware, only the secret link.
export const getKioskCode = createServerFn({ method: "POST" })
  .inputValidator(kioskTokenInput)
  .handler(async ({ data }) => (await load()).kioskCode(data));
export const approveOvertime = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(otInput)
  .handler(async ({ data }) => (await load()).approveOt(data));
export const saveOtNote = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(otNoteInput)
  .handler(async ({ data }) => (await load()).saveOtNote(data));
export const markEarly = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(earlyInput)
  .handler(async ({ data }) => (await load()).markEarly(data));
export const markLateLevel = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(lateLevelInput)
  .handler(async ({ data }) => (await load()).markLateLevel(data));
export const markShiftLeave = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(leaveInput)
  .handler(async ({ data }) => (await load()).markLeave(data));
export const markNoShow = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(noShowInput)
  .handler(async ({ data }) => (await load()).markNoShow(data));
export const getAttendanceMonth = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(monthSummaryInput)
  .handler(async ({ data }) => (await load()).monthSummary(data));
export const getOnShift = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(onShiftInput)
  .handler(async ({ data }) => (await load()).onShift(data));
