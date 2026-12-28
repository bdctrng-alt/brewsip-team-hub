import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { attachSession } from "./v1.functions";
import { mistakeInput, mistakesInput } from "./customer-mistake";

const load = () => import("./customer-mistake.server");
export const getMistakes = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(mistakesInput)
  .handler(async ({ data }) => (await load()).readMistakes(data));
export const saveMistake = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(mistakeInput)
  .handler(async ({ data }) => (await load()).writeMistake(data));
export const removeMistake = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(z.object({ id: z.uuid() }))
  .handler(async ({ data }) => (await load()).dropMistake(data.id));
