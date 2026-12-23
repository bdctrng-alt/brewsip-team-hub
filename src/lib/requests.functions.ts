import { createServerFn } from "@tanstack/react-start";
import { attachSession } from "./v1.functions";
import {
  answerRequestInput,
  approveRequestsInput,
  cancelRequestInput,
  createRequestInput,
  decideRequestInput,
  requestsInput,
} from "./requests";

const load = () => import("./requests.server");
export const getRequests = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(requestsInput)
  .handler(async ({ data }) => (await load()).readRequests(data));
export const createShiftRequest = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(createRequestInput)
  .handler(async ({ data }) => (await load()).createRequest(data));
export const answerShiftRequest = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(answerRequestInput)
  .handler(async ({ data }) => (await load()).answerRequest(data));
export const cancelShiftRequest = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(cancelRequestInput)
  .handler(async ({ data }) => (await load()).cancelRequest(data));
export const decideShiftRequest = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(decideRequestInput)
  .handler(async ({ data }) => (await load()).decideRequest(data));
export const approveShiftRequests = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(approveRequestsInput)
  .handler(async ({ data }) => (await load()).approveRequests(data));
