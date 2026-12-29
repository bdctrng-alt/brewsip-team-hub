import { createServerFn } from "@tanstack/react-start";
import { attachSession } from "./v1.functions";
import { overviewInput } from "./overview";

export const getStoreOverview = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(overviewInput)
  .handler(async ({ data }) => (await import("./overview.server")).readOverview(data));
export const getNoPay = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .handler(async () => (await import("./overview.server")).readNoPay());
