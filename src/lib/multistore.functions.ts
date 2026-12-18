import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { attachSession } from "./v1.functions";
import { storeLinkInput } from "./multistore";

export const getStoreLinks = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ employee_id: z.uuid() }))
  .handler(async ({ data }) =>
    (await import("./multistore.server")).readStoreLinks(data.employee_id),
  );
export const saveStoreLink = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(storeLinkInput)
  .handler(async ({ data }) => (await import("./multistore.server")).writeStoreLink(data));
