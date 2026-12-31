import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { attachSession } from "./v1.functions";
import { shipFeeInput, shipFeesInput } from "./ship-fee";

const load = () => import("./ship-fee.server");
export const getShipFees = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(shipFeesInput)
  .handler(async ({ data }) => (await load()).readShipFees(data));
export const saveShipFee = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(shipFeeInput)
  .handler(async ({ data }) => (await load()).writeShipFee(data));
export const removeShipFee = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(z.object({ id: z.uuid() }))
  .handler(async ({ data }) => (await load()).dropShipFee(data.id));
