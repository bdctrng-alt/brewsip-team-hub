import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { attachSession } from "./v1.functions";

export const getInbox = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .handler(async () => (await import("./inbox.server")).readInbox());

const seenInput = z.object({
  store: z.uuid(),
  kind: z.enum(["no_count", "cup_diff"]),
  days: z.array(z.iso.date()).min(1).max(7),
});
export const seenInbox = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(seenInput)
  .handler(async ({ data }) => (await import("./inbox.server")).markSeen(data));
