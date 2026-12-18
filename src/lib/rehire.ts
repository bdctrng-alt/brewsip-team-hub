import { z } from "zod";
import { formatDay } from "./employee-labels";

export type StatusEvent = {
  id: string;
  action: "resigned" | "rehired";
  date: string;
  reason: string | null;
  login_locked: boolean | null;
  by: string | null;
  at: string;
};
export type StatusEvents = { can_rehire: boolean; events: StatusEvent[] };

export const rehireInput = z.object({
  employee_id: z.uuid(),
  return_date: z.iso.date(),
  reason: z.string().trim().min(1, "Cần ghi lý do quay lại làm.").max(1000),
});

export function eventText(e: StatusEvent) {
  if (e.action === "rehired")
    return `Quay lại làm từ ${formatDay(e.date)}${e.reason ? ` · Lý do: ${e.reason}` : ""}${
      e.login_locked === false ? " · Đã mở khóa tài khoản" : ""
    }`;
  return `Nghỉ việc từ ${formatDay(e.date)}${e.reason ? ` · ${e.reason}` : ""}${
    e.login_locked ? " · Đã khóa tài khoản đăng nhập" : ""
  }`;
}
