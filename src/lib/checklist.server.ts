import { v1Caller } from "./v1.server";
import { contractOf } from "./contract.server";
import { fail } from "./db-error";
import type {
  ActInput,
  Backlog,
  ChecklistDay,
  CrewInput,
  InitiativeData,
  InitiativeInput,
  ManyInput,
  ManyResult,
  Report,
  ReportInput,
  Task,
  TaskHistory,
} from "./checklist";

/** Every rule (store, role, on shift, review, points) is checked by the database functions of SQL 61. */
async function call<T>(name: string, args: Record<string, unknown>, message: string): Promise<T> {
  const ctx = await v1Caller();
  const probe = await contractOf(ctx, "brewsip_checklist_contract");
  if (probe.error || Number(probe.data) < 61)
    throw new Error("Checklist theo ca đang được cập nhật. Báo Owner nếu kéo dài.");
  const r = await ctx.supabase.rpc(name, args);
  fail(r.error, message);
  return r.data as T;
}
export const readDay = (d: { store: string; date?: string | undefined }) =>
  call<ChecklistDay>(
    "brewsip_checklist_day",
    { _store: d.store, _date: d.date ?? null },
    "Không tải được checklist.",
  );
export const act = ({ task, action, ...data }: ActInput) =>
  call<Task>(
    "brewsip_checklist_act",
    { _task: task, _action: action, _data: data },
    "Không lưu được. Tải lại trang rồi thử lại.",
  );
export const actMany = (d: ManyInput) =>
  call<ManyResult>(
    "brewsip_checklist_act_many",
    { _tasks: d.tasks, _action: d.action },
    "Không lưu được. Tải lại trang rồi thử lại.",
  );
export const readHistory = (task: string) =>
  call<TaskHistory>("brewsip_checklist_task_history", { _task: task }, "Không tải được lịch sử.");
export const readBacklog = (d: { store: string; from: string; to: string }) =>
  call<Backlog>(
    "brewsip_checklist_backlog",
    { _store: d.store, _from: d.from, _to: d.to },
    "Không tải được việc tồn đọng.",
  );
export const readReport = (d: ReportInput) =>
  call<Report>(
    "brewsip_checklist_report",
    {
      _from: d.from,
      _to: d.to,
      _store: d.store ?? null,
      _employee: d.employee ?? null,
      _slot: d.slot ?? null,
      _category: d.category || null,
      _reason: d.reason || null,
    },
    "Không tải được báo cáo.",
  );
export async function saveCrew(d: CrewInput) {
  await call(
    "brewsip_checklist_crew_save",
    { _store: d.store, _date: d.date, _slot: d.slot, _staff: d.staff },
    "Không lưu được.",
  );
  return { ok: true };
}
export const readInitiative = (d: { store: string; month: string }) =>
  call<InitiativeData>(
    "brewsip_initiative_list",
    { _store: d.store, _month: d.month },
    "Không tải được điểm chủ động.",
  );
export async function awardInitiative(d: InitiativeInput) {
  await call(
    "brewsip_initiative_award",
    {
      _id: d.id,
      _store: d.store,
      _employee: d.employee ?? null,
      _date: d.date ?? null,
      _slot: d.slot ?? null,
      _category: d.category,
      _content: d.content,
      _points: d.points,
      _paths: d.paths,
      _task: d.task ?? null,
      _note: d.note,
    },
    "Không lưu được.",
  );
  return { ok: true };
}
export async function revokeInitiative(id: string) {
  await call("brewsip_initiative_revoke", { _id: id }, "Không thu hồi được.");
  return { ok: true };
}
