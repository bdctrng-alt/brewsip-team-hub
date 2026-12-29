import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { attachSession } from "./v1.functions";
import { addInput, raiseSettingsInput } from "./raise-suggest";
import { trialSaveInput, trialValues } from "./trial";
import { compensationInput, decideInput, proposeInput, raiseFilter, resubmitInput } from "./raise";

export const listRaiseCandidates = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ store: z.uuid().optional() }))
  .handler(async ({ data }) => (await import("./raise.server")).readCandidates(data));
export const listRaiseProposals = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(raiseFilter)
  .handler(async ({ data }) => (await import("./raise.server")).readProposals(data));
export const proposeRaise = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(proposeInput)
  .handler(async ({ data }) => (await import("./raise.server")).propose(data));
export const decideRaise = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(decideInput)
  .handler(async ({ data }) => (await import("./raise.server")).decide(data));
export const cancelRaise = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(z.object({ id: z.uuid() }))
  .handler(async ({ data }) => (await import("./raise.server")).cancel(data.id));
export const resubmitRaise = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(resubmitInput)
  .handler(async ({ data }) => (await import("./raise.server")).resubmit(data));
export const getCompensation = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ employee_id: z.uuid() }))
  .handler(async ({ data }) => (await import("./raise.server")).readCompensation(data.employee_id));
export const saveCompensation = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(compensationInput.and(z.object({ trial: trialValues.optional() })))
  .handler(async ({ data }) => (await import("./raise.server")).setCompensation(data));
export const saveTrial = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(trialSaveInput)
  .handler(async ({ data }) => (await import("./raise.server")).setTrial(data));
export const listRaiseSuggestions = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ store: z.uuid().optional() }))
  .handler(async ({ data }) => (await import("./raise.server")).readSuggestions(data));
export const saveRaiseSettings = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(raiseSettingsInput)
  .handler(async ({ data }) => (await import("./raise.server")).saveSettings(data));
export const proposeRaiseAdd = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(addInput)
  .handler(async ({ data }) => (await import("./raise.server")).proposeAdd(data));
