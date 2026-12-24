import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { attachSession } from "./v1.functions";
import { monthSchema } from "./revenue";
import {
  probationInput,
  settingsInput,
  sheetDecideInput,
  sheetReopenInput,
  sheetSaveInput,
  timesheetInput,
} from "./bonus-sheet";

const load = () => import("./bonus-sheet.server");
export const getBonusMonth = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ month: monthSchema, store: z.uuid().optional() }))
  .handler(async ({ data }) => (await load()).readMonth(data));
export const getStaffScores = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ month: monthSchema, store: z.uuid().optional() }))
  .handler(async ({ data }) => (await load()).readScores(data));
export const saveTimesheet = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(timesheetInput)
  .handler(async ({ data }) => (await load()).saveTimesheet(data));
export const setProbation = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(probationInput)
  .handler(async ({ data }) => (await load()).setProbation(data));
export const saveBonusSheet = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(sheetSaveInput)
  .handler(async ({ data }) => (await load()).saveSheet(data));
export const decideBonusSheet = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(sheetDecideInput)
  .handler(async ({ data }) => (await load()).decideSheet(data));
export const reopenBonusSheet = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(sheetReopenInput)
  .handler(async ({ data }) => (await load()).reopenSheet(data));
export const saveBonusSettings = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(settingsInput)
  .handler(async ({ data }) => (await load()).saveSettings(data));
export const getBonusSettings = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .handler(async () => (await load()).readSettings());
