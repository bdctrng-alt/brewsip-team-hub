import { z } from "zod";
import { BULK_MAX } from "./bulk";

// Xin nghỉ ca / nhờ làm hộ / đổi ca cho nhau (Owner 2026-12-20, SQL 41). The database checks every rule
// (own shift, 2 hours ahead, colleague free, manager approval); these are its shapes.

export type RequestKind = "leave" | "cover" | "swap";
export type RequestStatus =
  "waiting_cover" | "pending" | "approved" | "rejected" | "declined" | "cancelled";
export type ShiftRequest = {
  id: string;
  kind: RequestKind;
  date: string;
  shift_name: string;
  start: string;
  end: string;
  requester_id: string;
  requester_name: string;
  cover_id: string | null;
  cover_name: string | null;
  cover_date: string | null;
  cover_shift_name: string | null;
  cover_start: string | null;
  cover_end: string | null;
  reason: string;
  status: RequestStatus;
  decided_by_name: string | null;
  decided_at: string | null;
  decision_note: string | null;
  created_at: string;
};
export type RequestShift = {
  id: string;
  employee_id?: string;
  date: string;
  shift_name: string;
  start: string;
  end: string;
};
export type RequestsData = {
  can_decide: boolean;
  my_employee_id: string | null;
  lead_hours: number;
  my_shifts: RequestShift[];
  swap_shifts: RequestShift[];
  colleagues: { id: string; name: string }[];
  mine: ShiftRequest[];
  to_cover: ShiftRequest[];
  to_decide: ShiftRequest[];
  recent: ShiftRequest[];
};

export const KIND_LABEL: Record<RequestKind, string> = {
  leave: "Xin nghỉ",
  cover: "Nhờ làm hộ",
  swap: "Đổi ca cho nhau",
};
export const STATUS_LABEL: Record<RequestStatus, string> = {
  waiting_cover: "Chờ người kia đồng ý",
  pending: "Chờ quản lý duyệt",
  approved: "Đã duyệt",
  rejected: "Quản lý từ chối",
  declined: "Người kia từ chối",
  cancelled: "Đã hủy",
};

const uuid = z.uuid();
export const requestsInput = z.object({ store: uuid });
export const createRequestInput = z
  .object({
    assignment: uuid,
    kind: z.enum(["leave", "cover", "swap"]),
    cover: uuid.nullable(),
    cover_assignment: uuid.nullable(),
    reason: z.string().trim().min(1).max(500),
  })
  .refine((v) => v.kind === "leave" || v.cover, { message: "Chọn người" })
  .refine((v) => v.kind !== "swap" || v.cover_assignment, { message: "Chọn ca của người kia" });
export const answerRequestInput = z.object({ id: uuid, accept: z.boolean() });
export const cancelRequestInput = z.object({ id: uuid });
export const approveRequestsInput = z.object({ ids: z.array(uuid).min(1).max(BULK_MAX) });
export const decideRequestInput = z.object({
  id: uuid,
  approve: z.boolean(),
  note: z.string().max(500),
});
