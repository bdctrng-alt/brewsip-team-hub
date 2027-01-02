import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { attachSession } from "./v1.functions";
import {
  billDoneInput,
  billInput,
  countFixInput,
  countInput,
  dayInput,
  fixInput,
  handleCupInput,
  itemInput,
  sortInput,
  addSharedInput,
  chainSetInput,
  logInput,
  inInput,
  missedInput,
  morningInput,
  orderInput,
  reopenInput,
} from "./stock";

const load = () => import("./stock.server");
const one = z.object({ id: z.uuid() });
export const getStockDay = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(dayInput)
  .handler(async ({ data }) => (await load()).readDay(data));
export const getStockReport = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(dayInput)
  .handler(async ({ data }) => (await load()).readReport(data));
export const getStockIn = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(inInput)
  .handler(async ({ data }) => (await load()).stockIn(data));
export const getMissedCounts = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(missedInput)
  .handler(async ({ data }) => (await load()).missed(data.store));
export const getCupDays = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(missedInput)
  .handler(async ({ data }) => (await load()).cupDays(data.store));
export const handleCups = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(handleCupInput)
  .handler(async ({ data }) => (await load()).cupHandle(data));
export const logStock = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(logInput)
  .handler(async ({ data }) => (await load()).log(data));
export const finishBatch = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(one)
  .handler(async ({ data }) => (await load()).batchDone(data.id));
export const fixStock = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(fixInput)
  .handler(async ({ data }) => (await load()).fix(data));
export const sendCount = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(countInput)
  .handler(async ({ data }) => (await load()).count(data));
export const sendMorning = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(morningInput)
  .handler(async ({ data }) => (await load()).morning(data));
export const fixCount = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(countFixInput)
  .handler(async ({ data }) => (await load()).countFix(data));
export const reopenCount = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(reopenInput)
  .handler(async ({ data }) => (await load()).countReopen(data));
export const orderStock = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(orderInput)
  .handler(async ({ data }) => (await load()).order(data));
export const cancelOrder = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(one)
  .handler(async ({ data }) => (await load()).orderCancel(data.id));
export const saveStockItem = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(itemInput)
  .handler(async ({ data }) => (await load()).itemSave(data));
export const sortStockItems = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(sortInput)
  .handler(async ({ data }) => (await load()).itemSort(data));
export const addSharedStockItems = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(addSharedInput)
  .handler(async ({ data }) => (await load()).addShared(data));
export const getStockChain = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .handler(async () => (await load()).readChain());
export const setStockChain = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(chainSetInput)
  .handler(async ({ data }) => (await load()).chainSet(data));
export const addBill = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(billInput)
  .handler(async ({ data }) => (await load()).billAdd(data));
export const finishBill = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(billDoneInput)
  .handler(async ({ data }) => (await load()).billDone(data));
export const voidBill = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(one)
  .handler(async ({ data }) => (await load()).billVoid(data.id));
