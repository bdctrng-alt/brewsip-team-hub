import { z } from "zod";
import {
  itemSchema,
  pathSchema,
  weekdayText,
  type ChecklistItem,
  type Template,
} from "./operations";

/** SQL 61: checklist theo ca. One task keeps its id while it moves from shift to shift. */
export const SLOTS = { morning: "Ca sáng", afternoon: "Ca chiều", evening: "Ca tối" } as const;
export type Slot = keyof typeof SLOTS;
export const slotKeys = Object.keys(SLOTS) as Slot[];
export const slotSchema = z.enum(["morning", "afternoon", "evening"]);

export const REASONS = {
  busy: "Khách đông, không đủ thời gian",
  understaffed: "Thiếu nhân sự",
  no_stock: "Thiếu nguyên liệu, vật tư",
  equipment: "Thiết bị hỏng hoặc gặp sự cố",
  priority: "Phát sinh công việc ưu tiên khác",
  untrained: "Chưa được hướng dẫn hoặc chưa rõ quy trình",
  other: "Lý do khác",
} as const;
export type Reason = keyof typeof REASONS;
export const NO_REASON = "Chưa ghi lý do";
/** Marked "Không đạt" or "Miễn" by a manager: the shift never reported it as unfinished, so there is no reason to ask for. */
export const GRADED = "Quản lý chấm không đạt hoặc miễn";
export const reasonText = (r: string | null | undefined) =>
  r && r in REASONS ? REASONS[r as Reason] : r === "graded" ? GRADED : NO_REASON;

export type TaskStatus =
  | "pending"
  | "in_progress"
  | "completed"
  | "completed_early"
  | "blocked"
  | "transferred"
  | "cancelled";
export const STATUS: Record<TaskStatus, { label: string; tone: string }> = {
  pending: { label: "Chưa làm", tone: "bg-slate-100 text-slate-800" },
  in_progress: { label: "Đang làm", tone: "bg-blue-100 text-blue-900" },
  completed: { label: "Đã xong", tone: "bg-green-100 text-green-900" },
  completed_early: { label: "Ca khác đã làm trước", tone: "bg-teal-100 text-teal-900" },
  blocked: { label: "Chưa làm được", tone: "bg-red-100 text-red-900" },
  transferred: { label: "Ca trước chuyển sang", tone: "bg-amber-100 text-amber-950" },
  cancelled: { label: "Đã hủy", tone: "bg-slate-100 text-slate-600" },
};
export type ReviewStatus = "none" | "pending" | "objective" | "subjective" | "done";
export const REVIEW: Record<Exclude<ReviewStatus, "none">, { label: string; tone: string }> = {
  pending: { label: "Chờ xác minh", tone: "bg-violet-100 text-violet-900" },
  objective: { label: "Không tính lỗi", tone: "bg-green-100 text-green-900" },
  subjective: { label: "Tính lỗi", tone: "bg-orange-100 text-orange-950" },
  done: { label: "Đã làm nhưng quên tick", tone: "bg-green-100 text-green-900" },
};
export const PRIORITY = {
  high: "Ưu tiên cao",
  normal: "Bình thường",
  low: "Làm khi rảnh",
} as const;

export type Move = {
  seq: number;
  from_date: string;
  from_slot: Slot;
  to_date: string | null;
  to_slot: Slot | null;
  reason: Reason | null;
  note: string;
  paths: string[];
  reported_by: string | null;
  reported_at: string | null;
  /** Nobody of that shift wrote a reason, so the manager did when confirming. */
  by_manager: boolean;
  /** Written by the person looking at it. */
  mine: boolean;
  started_by: string | null;
  assigned_to: string | null;
  at: string;
};
/** One conclusion of a manager. Never changed afterwards: a new one is added. */
export type Decision = {
  decision: Exclude<ReviewStatus, "none">;
  reason?: Reason;
  note?: string;
  by: string | null;
  at: string;
};
export type Task = {
  id: string;
  store_id: string;
  run_id: string;
  item_id: string;
  label: string;
  guide: string;
  category: string;
  priority: keyof typeof PRIORITY;
  required: boolean;
  evidence_required: boolean;
  transferable: boolean;
  food: boolean;
  standard: string;
  shelf_hours: number | null;
  weight?: number;
  origin_date: string;
  origin_slot: Slot;
  due_at: string;
  /** SQL 101: nobody can tick it before this. Missing or null = may be done early. */
  opens_at?: string | null;
  holder_date: string;
  holder_slot: Slot;
  status: TaskStatus;
  carry_count: number;
  stopped_at: string | null;
  block_reason: Reason | null;
  block_note: string;
  block_paths: string[];
  blocked_at: string | null;
  done_at: string | null;
  done_date: string | null;
  done_slot: Slot | null;
  done_note: string;
  evidence_paths: string[];
  expires_at: string | null;
  review_status: ReviewStatus;
  reviewed_at: string | null;
  review_note: string;
  /** Something changed after the conclusion. It stands until a manager looks again. */
  review_again: boolean;
  /** Oldest first. */
  decisions: Decision[];
  /** What staff added to a reason already sent. seq = the shift it is about, 1 = the one a manager judges. */
  extra_reasons: { seq: number; reason: Reason; note?: string; by: string | null; at: string }[];
  assigned_to: string | null;
  assigned_name: string | null;
  first_name: string | null;
  started_name: string | null;
  blocked_name: string | null;
  done_name: string | null;
  reviewed_name: string | null;
  mine: boolean;
  moves: Move[];
  /** SQL 121: days since then on which nobody was at the store; they do not make a task late. */
  closed_days?: number;
  /** Backlog only: how busy the shift was, for the manager to weigh. */
  shift_busy?: boolean;
  shift_note?: string | null;
  /** Backlog only (SQL 97): who worked the shift, and the reports filed about this task. */
  crew?: string[];
  reports?: { name: string; points: number; status: "pending" | "approved" | "rejected" }[];
};
/** SQL 97: points of the report a manager may file with a conclusion. null = the rule is switched off. */
export type ReportPoints = {
  ticked: number | null;
  undone: number | null;
  /** SQL 98: points of a Nhẹ / Vừa / Nặng task found not done, for shifts from this day on. */
  levels?: number[] | null;
  levels_from?: string;
};
/** What each person at fault loses for this task; null while the month is still counted by percentage. */
export function taskCost(t: Pick<Task, "weight" | "origin_date">, r?: ReportPoints | null) {
  if (!r?.levels || !r.levels_from || t.origin_date < r.levels_from) return null;
  return r.levels[(t.weight ?? 2) - 1] ?? null;
}
/** Points of a report about this task: never less than the task itself. null = the rule is off. */
export function reportPoints(
  t: Pick<Task, "weight" | "origin_date">,
  kind: "ticked" | "undone",
  r?: ReportPoints | null,
) {
  const base = r?.[kind];
  return base ? Math.max(base, taskCost(t, r) ?? 0) : null;
}
export type SlotInfo = {
  slot: Slot;
  start: string;
  end: string;
  busy: boolean;
  scheduled: number;
  present: number;
  /** SQL 121: somebody is on the published schedule or has punched in. false = its list does not open. */
  manned?: boolean;
};
/** The day has lists, but nobody is in any shift (quán nghỉ, or the schedule is not published). */
export const nobodyIn = (d: Pick<ChecklistDay, "has_templates" | "slots">) =>
  d.has_templates && d.slots.length > 0 && d.slots.every((s) => s.manned === false);
export type ChecklistDay = {
  today: string;
  date: string;
  now_slot: Slot;
  my_slots: Slot[];
  on_shift: boolean;
  must_punch: boolean;
  can_perform: boolean;
  can_assign: boolean;
  can_manage: boolean;
  can_report: boolean;
  /** Missing before SQL 97, null for everybody below Quản lý. */
  report_rules?: ReportPoints | null;
  has_templates: boolean;
  slots: SlotInfo[];
  staff: { id: string; name: string }[];
  tasks: Task[];
};
export type TaskHistory = {
  created_at: string;
  created_by: string | null;
  moves: Move[];
  events: {
    action: string;
    by: string | null;
    at: string;
    detail: Record<string, string | number | boolean | null>;
  }[];
};
export const EVENT: Record<string, string> = {
  start: "bắt đầu làm",
  done: "đánh dấu xong",
  undo: "bỏ tick",
  block: "báo chưa làm được",
  explain: "bổ sung lý do",
  assign: "đổi người phụ trách",
  cancel: "hủy việc",
  review: "kết luận trách nhiệm",
  reject: "chấm không đạt, mở lại việc",
};

export const isOpen = (t: Pick<Task, "status">) =>
  ["pending", "in_progress", "blocked", "transferred"].includes(t.status);
export const isDone = (t: Pick<Task, "status">) =>
  t.status === "completed" || t.status === "completed_early";
/** Can still be done now. A task that must stay in its own shift (chốt két) ends with that shift. */
export const isLive = (t: Pick<Task, "status" | "stopped_at" | "transferable">) =>
  isOpen(t) && (!t.stopped_at || t.transferable);
/** May not be done yet: its shift, or its own hour, has not come (SQL 101). */
export const isLocked = (t: Pick<Task, "status" | "opens_at">, now = Date.now()) =>
  isOpen(t) && !!t.opens_at && Date.parse(t.opens_at) > now;
/** "Còn tồn", same rule as private.v1_cl_stuck. */
export const isStuck = (
  t: Pick<Task, "status" | "carry_count" | "transferable" | "review_status">,
) => isOpen(t) && t.carry_count > 0 && (t.transferable || t.review_status === "pending");
/** Left for more than a day the store was open: somebody has to step in. Same rule as "checklist_stuck" on Tổng quan. */
export const isOld = (t: Task, now = Date.now()) =>
  isStuck(t) &&
  t.transferable &&
  !!t.moves[0] &&
  now - Date.parse(t.moves[0].at) > (1 + (t.closed_days ?? 0)) * 24 * 3_600_000;
/** The first hand-over nobody explained. Not asked for once a manager found no fault. */
export const unexplained = (t: Pick<Task, "moves" | "review_status">) =>
  t.moves.find(
    (m) => !m.reason && (m.seq > 1 || ["pending", "subjective"].includes(t.review_status)),
  );
/**
 * A reason that was sent cannot be changed (Owner 2026-12-24), only added to: which shift the addition is about.
 * The shift that reported "Chưa làm được" now, or the first shift when it is the reader's own reason or a manager concluded on it.
 */
export const addReasonTo = (
  t: Pick<
    Task,
    "status" | "moves" | "carry_count" | "block_reason" | "review_status" | "reviewed_at"
  >,
) => {
  if (t.status === "blocked" && t.block_reason) return t.carry_count + 1;
  const m = t.moves[0];
  return m?.reason &&
    (m.mine || t.reviewed_at) &&
    ["pending", "subjective"].includes(t.review_status)
    ? 1
    : undefined;
};
/** Waits for a manager: no conclusion yet, "Chờ xác minh", or something changed after the conclusion. */
export const needsReview = (t: Pick<Task, "review_status" | "review_again">) =>
  t.review_status === "pending" || t.review_again;
/** Colour of a card: a person must see at a glance what kind of task it is. */
export function cardTone(t: Task, ahead = false) {
  if (t.status === "cancelled") return "border-l-slate-300 bg-card opacity-75";
  if (t.status === "completed_early") return "border-l-teal-500 bg-teal-50";
  if (isDone(t) && needsReview(t)) return "border-l-violet-500 bg-violet-50";
  if (isDone(t)) return "border-l-green-600 bg-green-50";
  if (!isLive(t)) return "border-l-violet-500 bg-violet-50";
  if (t.carry_count > 0) return "border-l-amber-500 bg-amber-50";
  if (t.status === "blocked") return "border-l-red-500 bg-red-50";
  return `bg-card ${ahead ? "border-l-teal-500" : "border-l-slate-400"}`;
}
const idx = (s: Slot) => slotKeys.indexOf(s);
const rank = { high: 0, normal: 1, low: 2 };
/** Open first, then by priority and deadline; those that cannot be done yet, then finished ones, go to the bottom. */
export function sortTasks(tasks: Task[]) {
  return [...tasks].sort(
    (a, b) =>
      Number(!isOpen(a)) - Number(!isOpen(b)) ||
      Number(isLocked(a)) - Number(isLocked(b)) ||
      rank[a.priority] - rank[b.priority] ||
      a.due_at.localeCompare(b.due_at),
  );
}

/**
 * The lists a person at the counter needs: own shift, what earlier shifts left, what can be done early for
 * later shifts today, and what this person already did for other shifts (early, or left by an earlier shift). A task is in one list only.
 */
export function staffLists(d: ChecklistDay) {
  const mine = d.my_slots.length ? d.my_slots : [d.now_slot];
  const own: Task[] = [];
  const backlog: Task[] = [];
  const ahead: Task[] = [];
  const early: Task[] = [];
  const rescued: Task[] = [];
  for (const t of d.tasks) {
    const today = t.origin_date === d.today;
    if (isLive(t) && t.carry_count > 0) backlog.push(t);
    else if (today && mine.includes(t.origin_slot)) own.push(t);
    else if (isDone(t) && t.mine && t.done_date === d.today)
      (t.status === "completed_early" ? early : rescued).push(t);
    else if (today && isLive(t)) {
      // Chốt két, đóng cửa… only make sense in their own shift: never offered early.
      if (idx(t.origin_slot) <= idx(d.now_slot)) own.push(t);
      else if (t.transferable && !isLocked(t)) ahead.push(t);
    }
  }
  return {
    slots: mine,
    own: sortTasks(own),
    backlog: sortTasks(backlog),
    ahead: sortTasks(ahead),
    early,
    rescued,
  };
}

/** Numbers for the manager's page: tasks belonging to that day, plus open ones left from earlier days. */
export function dayTotals(d: Pick<ChecklistDay, "tasks" | "date">) {
  const day = d.tasks.filter((t) => t.origin_date === d.date && t.status !== "cancelled");
  return {
    total: day.length,
    done: day.filter(isDone).length,
    open: day.filter(isOpen).length,
    backlog: d.tasks.filter(isStuck).length,
    early: day.filter((t) => t.status === "completed_early").length,
    review: d.tasks.filter(needsReview).length,
  };
}
export const isLate = (t: Task, now = Date.now()) =>
  isOpen(t) && t.carry_count === 0 && Date.parse(t.due_at) < now;
export const canUndo = (t: Task, d: Pick<ChecklistDay, "can_manage">, now = Date.now()) =>
  isDone(t) && (d.can_manage || (t.mine && now - Date.parse(t.done_at!) < 30 * 60_000));

const VN = "Asia/Ho_Chi_Minh";
export const hm = (iso: string) =>
  new Intl.DateTimeFormat("vi-VN", { timeZone: VN, hour: "2-digit", minute: "2-digit" }).format(
    new Date(iso),
  );
export const dm = (date: string) => date.slice(5, 10).split("-").reverse().join("/");
export const dmhm = (iso: string) =>
  `${hm(iso)} ${dm(new Date(Date.parse(iso) + 7 * 3_600_000).toISOString())}`;
export function age(from: string, now = Date.now()) {
  const h = Math.max(0, Math.floor((now - Date.parse(from)) / 3_600_000));
  return h < 1 ? "dưới 1 giờ" : h < 24 ? `${h} giờ` : `${Math.floor(h / 24)} ngày ${h % 24} giờ`;
}

export const dayInput = z.object({ store: z.uuid(), date: z.iso.date().optional() });
export const reasonSchema = z.enum(Object.keys(REASONS) as [Reason, ...Reason[]]);
export const actInput = z
  .object({
    task: z.uuid(),
    action: z.enum(["done", "undo", "block", "explain", "assign", "cancel", "review", "reject"]),
    note: z.string().max(1000).optional(),
    reason: reasonSchema.optional(),
    /** explain: which hand-over. */
    seq: z.number().int().min(1).optional(),
    paths: z.array(pathSchema).max(10).optional(),
    sop_ok: z.boolean().optional(),
    employee: z.uuid().nullable().optional(),
    decision: z.enum(["objective", "subjective", "done"]).optional(),
    /** reject: also file "Tick xong nhưng chưa làm" for the person who ticked. */
    report: z.boolean().optional(),
    /** review, "Tính lỗi": also file a report for this person. */
    report_employee: z.uuid().optional(),
  })
  .refine((d) => !["block", "explain"].includes(d.action) || !!d.reason, {
    message: "Chọn lý do chưa làm được.",
    path: ["reason"],
  })
  .refine((d) => d.decision !== "subjective" || !!d.note?.trim(), {
    message: "Ghi lý do vì sao tính lỗi.",
    path: ["note"],
  })
  .refine((d) => d.reason !== "other" || !!d.note?.trim(), {
    message: "Ghi rõ lý do khác là gì.",
    path: ["note"],
  });
export type ActInput = z.infer<typeof actInput>;
/** One decision for many tasks of "Việc tồn đọng" (SQL 121). */
export const manyInput = z.object({
  tasks: z.array(z.uuid()).min(1).max(100),
  action: z.enum(["cancel", "objective", "done"]),
});
export type ManyInput = z.infer<typeof manyInput>;
export type ManyResult = { done: number; left: number; why: string | null };
/** Which of the three fits: a finished task can only be judged; one already found at fault is left to its own card. */
export const fits = (t: Task, action: ManyInput["action"]) =>
  action === "objective"
    ? needsReview(t)
    : isOpen(t) && (action === "cancel" ? t.review_status !== "subjective" : needsReview(t));
export const backlogInput = z.object({
  store: z.uuid(),
  from: z.iso.date(),
  to: z.iso.date(),
});
export type Backlog = {
  can_manage: boolean;
  tasks: Task[];
  report_rules?: ReportPoints | null;
  people?: { id: string; name: string }[];
};

export const reportInput = z.object({
  store: z.uuid().optional(),
  from: z.iso.date(),
  to: z.iso.date(),
  employee: z.uuid().optional(),
  slot: slotSchema.optional(),
  category: z.string().max(60).optional(),
  reason: z.string().max(20).optional(),
});
export const crewInput = z.object({
  store: z.uuid(),
  date: z.iso.date(),
  slot: slotSchema,
  staff: z.array(z.uuid()).min(1, "Chọn ít nhất một người.").max(30),
});
export type CrewInput = z.infer<typeof crewInput>;
export type ReportInput = z.infer<typeof reportInput>;
/** assigned = on_time + early + forgot + objective + subjective + waiting + open. The others count some of the same tasks. */
export type Counts = {
  assigned: number;
  on_time: number;
  early: number;
  forgot: number;
  objective: number;
  subjective: number;
  waiting: number;
  open: number;
  moved: number;
  undone: number;
  missed: number;
  repeated: number;
};
export type Report = {
  from: string;
  to: string;
  total: Counts & { points: number };
  slots: (Counts & { key: Slot })[];
  stores: (Counts & { key: string; name: string })[];
  categories: (Counts & { key: string })[];
  tasks: (Counts & { key: string; name: string })[];
  reasons: (Counts & { key: string })[];
  /** Tasks nobody can be named for: kept out of "people". */
  nobody: number;
  /** The same tasks, once their shift is over, by shift: a manager says who worked it. */
  no_crew: {
    store: string;
    store_name: string;
    date: string;
    slot: Slot;
    tasks: number;
    can_fill: boolean;
  }[];
  crew: { store: string; id: string; name: string }[];
  people: (Counts & {
    id: string;
    name: string;
    done: number;
    ahead: number;
    rescued: number;
    points: number;
  })[];
  filters: { people: { id: string; name: string }[]; categories: string[] };
};
/** The shift a template belongs to; same rule as private.v1_cl_slot_of for templates made before SQL 61. */
export function slotOf(t: { slot?: Slot | null | undefined; kind: string; name: string }): Slot {
  const name = t.name.normalize("NFC");
  if (t.slot) return t.slot;
  if (/sáng/i.test(name)) return "morning";
  if (/chiều/i.test(name)) return "afternoon";
  if (/tối/i.test(name)) return "evening";
  return t.kind === "handover" ? "afternoon" : t.kind === "closing" ? "evening" : "morning";
}

/** Day, week (Mon–Sun) or month around a date. */
export function period(kind: "day" | "week" | "month", date: string) {
  const d = new Date(`${date}T00:00:00Z`);
  const iso = (x: Date) => x.toISOString().slice(0, 10);
  if (kind === "day") return { from: date, to: date };
  if (kind === "month")
    return {
      from: `${date.slice(0, 7)}-01`,
      to: iso(new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 0))),
    };
  const back = (d.getUTCDay() + 6) % 7;
  const start = new Date(d.getTime() - back * 86_400_000);
  return { from: iso(start), to: iso(new Date(start.getTime() + 6 * 86_400_000)) };
}

export const INITIATIVE = {
  early_work: "Làm trước việc của ca khác",
  extra_cleaning: "Vệ sinh khu vực chưa được giao",
  prepare_stock: "Chuẩn bị nguyên liệu cho ca sau",
  help_colleague: "Hỗ trợ đồng nghiệp",
  solve_problem: "Phát hiện và xử lý vấn đề",
  improvement: "Đề xuất cải thiện cửa hàng",
} as const;
export type InitiativeCategory = keyof typeof INITIATIVE;
export const initiativeInput = z.object({
  id: z.uuid(),
  store: z.uuid(),
  category: z.enum([
    "early_work",
    "extra_cleaning",
    "prepare_stock",
    "help_colleague",
    "solve_problem",
    "improvement",
  ]),
  content: z.string().trim().min(1).max(1000),
  /** null: the manager looked at the task and gives nothing. */
  points: z.number().int().min(1).max(10).nullable(),
  paths: z.array(pathSchema).max(10),
  note: z.string().max(1000),
  /** A finished task: person, day and shift come from the task itself. */
  task: z.uuid().optional(),
  employee: z.uuid().optional(),
  date: z.iso.date().optional(),
  slot: slotSchema.optional(),
});
export type InitiativeInput = z.infer<typeof initiativeInput>;
export const initiativeListInput = z.object({
  store: z.uuid(),
  month: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/),
});
export type InitiativeItem = {
  id: string;
  employee_id: string;
  name: string;
  date: string;
  slot: Slot;
  category: InitiativeCategory;
  content: string;
  points: number | null;
  paths: string[];
  task_id: string | null;
  task_slot: Slot | null;
  status: "approved" | "skipped" | "revoked";
  note: string;
  by: string | null;
  at: string;
  revoked_by: string | null;
  revoked_at: string | null;
};
/** Work done for another shift that no manager has looked at yet. */
export type InitiativeWaiting = {
  task_id: string;
  label: string;
  employee_id: string;
  name: string;
  date: string;
  slot: Slot;
  done_at: string;
  origin_date: string;
  origin_slot: Slot;
  early: boolean;
  note: string;
  paths: string[];
};
export type InitiativeData = {
  staff: { id: string; name: string }[];
  waiting: InitiativeWaiting[];
  totals: { id: string; name: string; points: number; count: number }[];
  items: InitiativeItem[];
};

/** What is special about a task of a template, in a few words; an ordinary task gives nothing. */
export function itemNotes(i: ChecklistItem) {
  return [
    weekdayText(i.weekdays),
    i.priority && i.priority !== "normal" ? PRIORITY[i.priority] : "",
    i.evidence_required ? "Cần chụp ảnh" : "",
    i.transferable === false ? "Phải xong trong ca" : "",
    i.no_early ? (i.open_from ? `Làm từ ${i.open_from}` : "Không làm trước") : "",
  ].filter(Boolean);
}

/** Two names count as one task whatever their capitals and spaces. */
export const sameLabel = (label: string) =>
  label.normalize("NFC").trim().replace(/\s+/g, " ").toLocaleLowerCase("vi");
/** The list(s) in use for a shift, and whether the task is already there, whatever its capitals and spaces. */
export function shiftHas(templates: Template[], slot: Slot, label: string) {
  const used = templates.filter((t) => t.is_active && slotOf(t) === slot);
  return {
    template: used[0],
    has: used.some((t) => t.items.some((i) => sameLabel(i.label) === sameLabel(label))),
  };
}
export const sharedTasks = z.object({
  store_id: z.uuid(),
  adds: z
    .array(z.object({ slot: slotSchema, item: itemSchema }))
    .min(1)
    .max(200),
});
export type SharedTasks = z.infer<typeof sharedTasks>;
/**
 * One task for several shifts (Owner 2027-01-01: "bật nhạc, ca nào cũng phải bật"): the lists to save, each with the
 * tasks it does not have yet, so sending the same thing twice adds nothing twice. The person and the hour belong to
 * one shift and stay behind.
 */
export function addToShifts(templates: Template[], adds: SharedTasks["adds"]) {
  const changed = new Map<string, Template>();
  for (const { slot, item } of adds) {
    const now = templates.map((t) => changed.get(t.id) ?? t);
    const { template, has } = shiftHas(now, slot, item.label);
    if (!template) throw new Error(`${SLOTS[slot]} chưa có mẫu checklist nào đang dùng.`);
    if (has) continue;
    if (template.items.length >= 100) throw new Error(`Mẫu “${template.name}” đã đủ 100 việc.`);
    const { assignee: _, open_from: __, time: ___, ...rest } = item;
    changed.set(template.id, {
      ...template,
      items: [...template.items, { ...rest, id: crypto.randomUUID() }],
    });
  }
  return [...changed.values()];
}
