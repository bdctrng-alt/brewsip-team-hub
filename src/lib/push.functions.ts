import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { attachSession } from "./v1.functions";
import { PUSH_GROUPS, type PushGroup } from "./push";

const endpoint = z.url().max(1000);
export const getPushState = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(z.object({ endpoint: endpoint.nullable() }))
  .handler(async ({ data }) => (await import("./push.server")).readPushState(data.endpoint));
export const savePush = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(
    z.object({
      endpoint,
      p256dh: z.string().max(200),
      auth: z.string().max(100),
      agent: z.string().max(300),
    }),
  )
  .handler(async ({ data }) => (await import("./push.server")).savePhone(data));
export const removePush = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(z.object({ endpoint }))
  .handler(async ({ data }) => (await import("./push.server")).removePhone(data.endpoint));
export const savePushGroups = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(
    z.object({ off: z.array(z.enum(Object.keys(PUSH_GROUPS) as [PushGroup, ...PushGroup[]])) }),
  )
  .handler(async ({ data }) => (await import("./push.server")).savePushOff(data.off));
export const testPush = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(z.object({ endpoint }))
  .handler(async ({ data }) => (await import("./push.server")).testPhone(data.endpoint));
