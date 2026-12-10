import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { attachSession } from "./v1.functions";
import { decideInput, proposeInput, raiseFilter } from "./raise";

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
