import { createServerFn } from "@tanstack/react-start";
import { attachSession } from "./v1.functions";

export const getBirthdaysToday = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .handler(async () => (await import("./birthdays.server")).readBirthdaysToday());
