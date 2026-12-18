import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { attachSession } from "./v1.functions";
import { rehireInput } from "./rehire";

export const getStatusEvents = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ employee_id: z.uuid() }))
  .handler(async ({ data }) =>
    (await import("./rehire.server")).readStatusEvents(data.employee_id),
  );
export const rehireEmployee = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(rehireInput)
  .handler(async ({ data }) => (await import("./rehire.server")).rehire(data));
