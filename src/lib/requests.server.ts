import type { z } from "zod";
import { v1Caller } from "./v1.server";
import type {
  RequestsData,
  answerRequestInput,
  approveRequestsInput,
  cancelRequestInput,
  createRequestInput,
  decideRequestInput,
  requestsInput,
} from "./requests";
import { fail } from "./db-error";
import { runBulk } from "./bulk";

export const REQUESTS_LOCKED =
  "Chưa dùng được: ứng dụng đang được cập nhật. Báo Owner nếu kéo dài.";

export async function readRequests(input: z.infer<typeof requestsInput>) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_shift_requests", { _store: input.store });
  fail(r.error, REQUESTS_LOCKED);
  return r.data as RequestsData;
}
export async function createRequest(input: z.infer<typeof createRequestInput>) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_shift_request_create", {
    _assignment: input.assignment,
    _kind: input.kind,
    _cover: input.cover,
    _reason: input.reason,
    _cover_assignment: input.cover_assignment,
  });
  fail(r.error, "Không gửi được yêu cầu.");
  return { ok: true };
}
export async function answerRequest(input: z.infer<typeof answerRequestInput>) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_shift_request_answer", {
    _id: input.id,
    _accept: input.accept,
  });
  fail(r.error, "Không lưu được.");
  return { ok: true };
}
export async function cancelRequest(input: z.infer<typeof cancelRequestInput>) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_shift_request_cancel", { _id: input.id });
  fail(r.error, "Không hủy được.");
  return { ok: true };
}
/** "Duyệt nhiều một lần": approval only, each through the same database check. */
export async function approveRequests(input: z.infer<typeof approveRequestsInput>) {
  const { supabase } = await v1Caller();
  return runBulk(
    input.ids.map((id) => ({ id })),
    async ({ id }) => {
      const r = await supabase.rpc("brewsip_shift_request_decide", {
        _id: id,
        _approve: true,
        _note: "",
      });
      fail(r.error, "Không duyệt được.");
    },
  );
}
export async function decideRequest(input: z.infer<typeof decideRequestInput>) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_shift_request_decide", {
    _id: input.id,
    _approve: input.approve,
    _note: input.note,
  });
  fail(r.error, "Không lưu được.");
  return { ok: true };
}
