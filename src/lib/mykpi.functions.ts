import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { attachSession } from "./v1.functions";

export const getMyKpi = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ month: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/) }))
  .handler(async ({ data }) => (await import("./mykpi.server")).readMyKpi(data.month));
