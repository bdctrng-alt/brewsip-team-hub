import { createServerFn } from "@tanstack/react-start";
import { attachSession } from "./v1.functions";

export const getInbox = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .handler(async () => (await import("./inbox.server")).readInbox());
