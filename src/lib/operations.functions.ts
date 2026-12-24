import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { attachSession } from "./v1.functions";
import { materialDecision, materialInput, templateInput, pathSchema } from "./operations";
export const listTraining = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(
    z.object({
      store: z.uuid().optional(),
      q: z.string().max(200).optional(),
      status: z
        .enum(["draft", "review", "published", "archived", "rejected", "changes_requested"])
        .optional(),
      category: z.uuid().optional(),
      page: z.number().int().positive().optional(),
    }),
  )
  .handler(async ({ data }) => (await import("./operations.server")).readTraining(data));
export const saveMaterial = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(materialInput)
  .handler(async ({ data }) => (await import("./operations.server")).writeMaterial(data));
export const decideMaterial = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(materialDecision)
  .handler(async ({ data }) => (await import("./operations.server")).decideMaterial(data));
export const saveCategory = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(
    z.object({
      id: z.uuid().optional(),
      store_id: z.uuid(),
      name: z.string().trim().min(1).max(200),
      is_archived: z.boolean(),
    }),
  )
  .handler(async ({ data }) => (await import("./operations.server")).writeCategory(data));
export const acknowledgeTraining = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(z.object({ id: z.uuid(), revision: z.number().int().positive() }))
  .handler(async ({ data }) => (await import("./operations.server")).acknowledge(data));
export const listChecklists = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(
    z.object({
      store: z.uuid().optional(),
      date: z.iso.date(),
      kind: z.enum(["shift", "opening", "handover", "closing"]).optional(),
      q: z.string().max(200).optional(),
      page: z.number().int().positive().optional(),
    }),
  )
  .handler(async ({ data }) => (await import("./operations.server")).readChecklists(data));
export const saveTemplate = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(templateInput)
  .handler(async ({ data }) => (await import("./operations.server")).writeTemplate(data));
export const startShift = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(
    z.object({
      template_id: z.uuid(),
      run_date: z.iso.date(),
      shift: z.string().trim().min(1).max(80),
    }),
  )
  .handler(async ({ data }) => (await import("./operations.server")).startRun(data));
export const startDay = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(z.object({ store_id: z.uuid(), run_date: z.iso.date() }))
  .handler(async ({ data }) => (await import("./operations.server")).startDayRuns(data));
export const getShift = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ id: z.uuid() }))
  .handler(async ({ data }) => (await import("./operations.server")).readRun(data.id));
export const saveResponse = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(
    z.object({
      run_id: z.uuid(),
      item_id: z.uuid(),
      completed: z.boolean(),
      note: z.string().max(2000),
      evidence_paths: z.array(pathSchema).max(10),
    }),
  )
  .handler(async ({ data }) => (await import("./operations.server")).writeResponse(data));
export const saveShiftInfo = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(z.object({ id: z.uuid(), busy: z.boolean(), note: z.string().trim().max(2000) }))
  .handler(async ({ data }) => (await import("./operations.server")).writeRunInfo(data));
export const completeShift = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(z.object({ id: z.uuid() }))
  .handler(async ({ data }) => (await import("./operations.server")).finishRun(data.id));
export const uploadOperationalFile = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator((data: FormData) => {
    if (!(data instanceof FormData)) throw new Error("Tệp không hợp lệ");
    z.object({ kind: z.enum(["materials", "runs", "initiative"]), id: z.uuid() }).parse({
      kind: data.get("kind"),
      id: data.get("id"),
    });
    return data;
  })
  .handler(async ({ data }) => (await import("./operations.server")).uploadFile(data));
export const readOperationalFile = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ path: pathSchema }))
  .handler(async ({ data }) => (await import("./operations.server")).signedFile(data.path));
export const getOperationalProgress = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ store: z.uuid().optional() }))
  .handler(async ({ data }) => (await import("./operations.server")).readProgress(data.store));
