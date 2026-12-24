import { describe, expect, it } from "vitest";
import {
  actInput,
  canUndo,
  dayTotals,
  initiativeInput,
  isLate,
  isStuck,
  period,
  canAddReason,
  needsBasisNote,
  needsReview,
  staffReason,
  slotOf,
  staffLists,
  unexplained,
  type ChecklistDay,
  type Move,
  type Task,
} from "@/lib/checklist";
import { itemSchema } from "@/lib/operations";

const task = (id: string, x: Partial<Task> = {}): Task => ({
  id,
  store_id: "s",
  run_id: "r",
  item_id: id,
  label: id,
  guide: "",
  category: "",
  priority: "normal",
  required: true,
  evidence_required: false,
  transferable: true,
  food: false,
  standard: "",
  shelf_hours: null,
  origin_date: "2026-12-24",
  origin_slot: "morning",
  due_at: "2026-12-24T05:00:00Z",
  holder_date: "2026-12-24",
  holder_slot: "morning",
  status: "pending",
  carry_count: 0,
  stopped_at: null,
  block_reason: null,
  block_note: "",
  block_paths: [],
  blocked_at: null,
  done_at: null,
  done_date: null,
  done_slot: null,
  done_note: "",
  evidence_paths: [],
  expires_at: null,
  review_status: "none",
  reviewed_at: null,
  review_note: "",
  review_basis: null,
  review_again: false,
  decisions: [],
  extra_reasons: [],
  assigned_to: null,
  assigned_name: null,
  first_name: null,
  started_name: null,
  blocked_name: null,
  done_name: null,
  reviewed_name: null,
  mine: false,
  moves: [],
  ...x,
});
const day = (tasks: Task[], x: Partial<ChecklistDay> = {}): ChecklistDay => ({
  today: "2026-12-24",
  date: "2026-12-24",
  now_slot: "afternoon",
  my_slots: ["afternoon"],
  on_shift: true,
  must_punch: false,
  can_perform: true,
  can_assign: false,
  can_manage: false,
  can_report: false,
  has_templates: true,
  slots: [],
  staff: [],
  tasks,
  ...x,
});
const ids = (l: Task[]) => l.map((t) => t.id);

describe("checklist theo ca", () => {
  it("puts each task in one list: own shift, left by an earlier shift, can be done early", () => {
    const l = staffLists(
      day([
        task("own", { origin_slot: "afternoon" }),
        task("urgent", { origin_slot: "afternoon", priority: "high" }),
        task("left", { status: "transferred", carry_count: 1, holder_slot: "afternoon" }),
        task("next", { origin_slot: "evening" }),
        task("closing", { origin_slot: "evening", transferable: false }),
        task("nextdone", { origin_slot: "evening", status: "completed_early" }),
        task("helped", {
          origin_slot: "evening",
          status: "completed_early",
          mine: true,
          done_date: "2026-12-24",
        }),
        task("rescued", {
          status: "completed",
          carry_count: 1,
          mine: true,
          done_date: "2026-12-24",
        }),
        // Moved for three days: still to be done.
        task("old", {
          origin_date: "2026-12-20",
          status: "transferred",
          carry_count: 9,
          stopped_at: "2026-12-23T16:00:00Z",
        }),
        task("stopped", { stopped_at: "2026-12-24T05:00:00Z", transferable: false }),
      ]),
    );
    expect(ids(l.own)).toEqual(["urgent", "own"]);
    expect(ids(l.backlog)).toEqual(["left", "old"]);
    expect(ids(l.ahead)).toEqual(["next"]);
    expect(ids(l.early)).toEqual(["helped"]);
    expect(ids(l.rescued)).toEqual(["rescued"]);
  });
  it("shows the shift running now to someone without a shift in the schedule", () => {
    const l = staffLists(day([task("a", { origin_slot: "afternoon" })], { my_slots: [] }));
    expect(l.slots).toEqual(["afternoon"]);
    expect(ids(l.own)).toEqual(["a"]);
  });
  it("counts the day without cancelled tasks, and backlog from earlier days", () => {
    const n = dayTotals(
      day([
        task("a", { status: "completed" }),
        task("b", { status: "completed_early" }),
        task("c", { status: "cancelled" }),
        task("d", { status: "transferred", carry_count: 1, review_status: "pending" }),
        task("e", { origin_date: "2026-12-23", status: "transferred", carry_count: 2 }),
      ]),
    );
    expect(n).toEqual({ total: 3, done: 2, open: 1, backlog: 2, early: 1, review: 1 });
  });
  it("counts work that may not change shift as left only until a manager decides", () => {
    const closing = task("a", {
      transferable: false,
      carry_count: 1,
      stopped_at: "2026-12-24T05:00:00Z",
      review_status: "pending",
    });
    expect(isStuck(closing)).toBe(true);
    expect(isStuck({ ...closing, review_status: "subjective" })).toBe(false);
    expect(isStuck({ ...closing, transferable: true, review_status: "subjective" })).toBe(true);
  });
  it("asks for the first hand-over without a reason, not for one a manager has decided", () => {
    const move = (seq: number, reason: Move["reason"]) => ({ seq, reason }) as Move;
    expect(unexplained({ review_status: "pending", moves: [move(1, null)] })?.seq).toBe(1);
    expect(unexplained({ review_status: "objective", moves: [move(1, null)] })).toBeUndefined();
    expect(
      unexplained({ review_status: "pending", moves: [move(1, "busy"), move(2, null)] })?.seq,
    ).toBe(2);
  });
  it("keeps a conclusion when staff add a reason, and asks the manager to look again", () => {
    expect(needsReview({ review_status: "subjective", review_again: true })).toBe(true);
    expect(needsReview({ review_status: "pending", review_again: false })).toBe(true);
    expect(needsReview({ review_status: "subjective", review_again: false })).toBe(false);
    const moves = [{ seq: 1, reason: "busy" } as Move];
    const at = "2026-12-24T06:09:25Z";
    expect(canAddReason({ moves, review_status: "subjective", reviewed_at: at })).toBe(true);
    expect(canAddReason({ moves, review_status: "objective", reviewed_at: at })).toBe(false);
    expect(canAddReason({ moves, review_status: "pending", reviewed_at: null })).toBe(false);
  });
  it("makes the manager write only for a fault that does not rest on the staff reason", () => {
    expect(needsBasisNote("objective", null, null)).toBe(false);
    expect(needsBasisNote("pending", null, null)).toBe(false);
    expect(needsBasisNote("subjective", "agree", "no_stock")).toBe(false);
    expect(needsBasisNote("subjective", "other", "no_stock")).toBe(true);
    expect(needsBasisNote("subjective", null, null)).toBe(true);
    const m = { seq: 1, reason: "busy", by_manager: true } as Move;
    expect(staffReason({ moves: [m], block_reason: null, extra_reasons: [] })).toBeFalsy();
    expect(
      staffReason({ moves: [{ ...m, by_manager: false }], block_reason: null, extra_reasons: [] }),
    ).toBe("busy");
  });
  it("lets staff undo their own tick for 30 minutes, a manager always", () => {
    const t = task("a", { status: "completed", mine: true, done_at: "2026-12-24T03:00:00Z" });
    const at = (m: number) => Date.parse("2026-12-24T03:00:00Z") + m * 60_000;
    expect(canUndo(t, { can_manage: false }, at(29))).toBe(true);
    expect(canUndo(t, { can_manage: false }, at(31))).toBe(false);
    expect(canUndo({ ...t, mine: false }, { can_manage: false }, at(1))).toBe(false);
    expect(canUndo(t, { can_manage: true }, at(500))).toBe(true);
  });
  it("marks a task late only in its own shift", () => {
    const now = Date.parse("2026-12-24T06:00:00Z");
    expect(isLate(task("a"), now)).toBe(true);
    expect(isLate(task("a", { status: "completed" }), now)).toBe(false);
    expect(isLate(task("a", { status: "transferred", carry_count: 1 }), now)).toBe(false);
  });
  it("works out day, week and month", () => {
    expect(period("week", "2026-12-24")).toEqual({ from: "2026-12-21", to: "2026-12-27" });
    expect(period("week", "2026-12-27")).toEqual({ from: "2026-12-21", to: "2026-12-27" });
    expect(period("month", "2027-02-10")).toEqual({ from: "2027-02-01", to: "2027-02-28" });
  });
  it("reads the shift of templates made before, by name then by kind", () => {
    expect(slotOf({ kind: "opening", name: "Ủ cà phê" })).toBe("morning");
    expect(slotOf({ kind: "shift", name: "Checklist ca CHIỀU" })).toBe("afternoon");
    expect(slotOf({ kind: "shift", name: "Ca tối".normalize("NFD") })).toBe("evening");
    expect(slotOf({ kind: "closing", name: "Đóng quán" })).toBe("evening");
    expect(slotOf({ slot: "evening", kind: "shift", name: "Ca sáng" })).toBe("evening");
  });
  it("refuses unknown actions, reasons and points out of range", () => {
    const id = "11111111-1111-4111-8111-111111111111";
    expect(actInput.safeParse({ task: id, action: "delete" }).success).toBe(false);
    expect(actInput.safeParse({ task: id, action: "block", reason: "lazy" }).success).toBe(false);
    expect(actInput.safeParse({ task: id, action: "block" }).success).toBe(false);
    expect(actInput.safeParse({ task: id, action: "block", reason: "untrained" }).success).toBe(
      true,
    );
    const other = { task: id, action: "explain", reason: "other" };
    expect(actInput.safeParse({ ...other, note: " " }).success).toBe(false);
    expect(actInput.safeParse({ ...other, note: "Mất điện" }).success).toBe(true);
    const base = {
      id,
      store: id,
      note: "",
      category: "extra_cleaning",
      content: "x",
      paths: [],
    };
    expect(initiativeInput.safeParse({ ...base, points: 10 }).success).toBe(true);
    expect(initiativeInput.safeParse({ ...base, points: null }).success).toBe(true);
    expect(initiativeInput.safeParse({ ...base, points: 11 }).success).toBe(false);
  });
  it("keeps old template items valid", () => {
    const id = "11111111-1111-4111-8111-111111111111";
    expect(
      itemSchema.safeParse({ id, label: "Lau bàn", required: true, evidence_required: false })
        .success,
    ).toBe(true);
  });
});
