import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { attachSession } from "./v1.functions";
import {
  ruleInput,
  reportInput,
  approveManyInput,
  decisionInput,
  explanationInput,
  cancelInput,
  reviewInput,
  metricFilter,
} from "./performance";
export const listViolations = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(
    z.object({
      store: z.uuid().optional(),
      employee: z.uuid().optional(),
      status: z.enum(["pending", "approved", "rejected"]).optional(),
      from: z.iso.date().optional(),
      to: z.iso.date().optional(),
      page: z.number().int().positive().default(1),
    }),
  )
  .handler(async ({ data }) => (await import("./performance.server")).readViolations(data));
export const saveRule = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(ruleInput)
  .handler(async ({ data }) => (await import("./performance.server")).writeRule(data));
export const createViolation = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(reportInput)
  .handler(async ({ data }) => (await import("./performance.server")).reportViolation(data));
export const decideViolation = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(decisionInput)
  .handler(async ({ data }) => (await import("./performance.server")).decide(data));
export const approveViolations = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(approveManyInput)
  .handler(async ({ data }) => (await import("./performance.server")).approveMany(data));
export const explainViolation = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(explanationInput)
  .handler(async ({ data }) => (await import("./performance.server")).explain(data));
export const cancelViolationFn = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(cancelInput)
  .handler(async ({ data }) => (await import("./performance.server")).cancelViolation(data));
export const getViolationNotice = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .handler(async () => (await import("./performance.server")).readViolationNotice());
export const getViolation = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ id: z.uuid() }))
  .handler(async ({ data }) => (await import("./performance.server")).readViolation(data.id));
export const getPerformance = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(metricFilter)
  .handler(async ({ data }) => (await import("./performance.server")).readPerformance(data));
export const listReviews = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(
    z.object({
      store: z.uuid().optional(),
      employee: z.uuid().optional(),
      month: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/),
      page: z.number().int().positive().default(1),
    }),
  )
  .handler(async ({ data }) => (await import("./performance.server")).readReviews(data));
export const saveReview = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(reviewInput)
  .handler(async ({ data }) => (await import("./performance.server")).writeReview(data));
export const uploadViolationEvidence = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator((data: FormData) => {
    if (!(data instanceof FormData)) throw new Error("Tệp không hợp lệ");
    z.uuid().parse(data.get("id"));
    return data;
  })
  .handler(async ({ data }) => (await import("./performance.server")).uploadEvidence(data));
export const openViolationEvidence = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ id: z.uuid() }))
  .handler(async ({ data }) => (await import("./performance.server")).openEvidence(data.id));
export const getRuleHistory = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ id: z.uuid(), page: z.number().int().positive().default(1) }))
  .handler(async ({ data }) => (await import("./performance.server")).readRuleHistory(data));
export const getPerformanceEmployees = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ store: z.uuid().optional() }))
  .handler(async ({ data }) =>
    (await import("./performance.server")).readPerformanceEmployees(data.store),
  );
