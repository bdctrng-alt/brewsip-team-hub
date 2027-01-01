import { beforeEach, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

const save = vi.hoisted(() => vi.fn(async (_: { data: BoardInput }) => ({ ok: true })));
const list = vi.hoisted(() => vi.fn(async () => ({ templates: [] as unknown[] })));
vi.mock("@tanstack/react-start", () => ({ useServerFn: (f: unknown) => f }));
vi.mock("@/lib/operations.functions", () => ({ listChecklists: list, saveTaskBoard: save }));
vi.mock("@/components/ChecklistDay", () => ({ useChecklistDay: () => ({ data: undefined }) }));
import { TaskBoard } from "@/components/TaskBoard";
import {
  addLines,
  boardInput,
  boardProblem,
  changedLists,
  patchRow,
  removeRow,
  toBoard,
  toggleSlot,
  type BoardInput,
} from "@/lib/task-board";
import { slotOf } from "@/lib/checklist";
import type { ChecklistItem, Template } from "@/lib/operations";

const uuid = (n: number) => `55555555-5555-4555-8555-${String(n).padStart(12, "0")}`;
const item = (n: number, label: string, more: Partial<ChecklistItem> = {}): ChecklistItem => ({
  ...{ id: uuid(n), label, required: true, evidence_required: false },
  ...more,
});
const store = uuid(900);
const lists = (
  [
    ["morning", [item(1, "Bật nhạc", { weight: 1 }), item(2, "Quét sân")]],
    ["afternoon", [item(3, "Lau kính", { weekdays: [2, 6] }), item(4, "bật  nhạc", { weight: 3 })]],
    ["evening", [item(5, "Chốt két", { transferable: false, no_early: true, open_from: "21:00" })]],
  ] as const
).map(([slot, items], n) => ({
  ...{ id: uuid(100 + n), store_id: store, name: slot, kind: "shift", slot, is_active: true },
  ...{ version: n + 1, items: [...items] },
})) as unknown as Template[];
const labels = (t: Template[]) => t.map((x) => [slotOf(x), x.items.map((i) => i.label)]);

it("shows a task once, and an untouched board has nothing to save", () => {
  const b = toBoard(lists);
  expect(b.rows.map((r) => [r.proto.label, Object.keys(r.cells)])).toEqual([
    ["Bật nhạc", ["morning", "afternoon"]],
    ["Quét sân", ["morning"]],
    ["Lau kính", ["afternoon"]],
    ["Chốt két", ["evening"]],
  ]);
  expect(changedLists(b)).toEqual([]);
  expect(boardProblem(b)).toBeNull();
});
it("keeps two tasks of one name in one shift apart", () => {
  const t = { ...lists[0]!, items: [item(1, "Lau bàn"), item(2, "Lau bàn")] };
  expect(toBoard([t]).rows).toHaveLength(2);
});
it("adds and takes out shifts, touching only those lists; ticking again brings back what was there", () => {
  const b = toBoard(lists);
  let rows = toggleSlot(b, uuid(1), "evening");
  rows = toggleSlot({ ...b, rows }, uuid(1), "afternoon");
  expect(labels(changedLists({ ...b, rows }))).toEqual([
    ["afternoon", ["Lau kính"]],
    ["evening", ["Chốt két", "Bật nhạc"]],
  ]);
  rows = toggleSlot({ ...b, rows }, uuid(1), "evening");
  rows = toggleSlot({ ...b, rows }, uuid(1), "afternoon");
  expect(changedLists({ ...b, rows })).toEqual([]);
});
it("a shift gets its own copy, without the hour, and ca sáng without the lock", () => {
  const b = toBoard(lists);
  let rows = toggleSlot(b, uuid(5), "morning");
  rows = toggleSlot({ ...b, rows }, uuid(5), "afternoon");
  const { morning, afternoon } = rows.find((r) => r.id === uuid(5))!.cells;
  expect(morning).toEqual(item(0, "Chốt két", { transferable: false, id: morning!.id }));
  expect(afternoon).toMatchObject({ no_early: true, transferable: false });
  expect(afternoon).not.toHaveProperty("open_from");
  expect(new Set([uuid(5), morning!.id, afternoon!.id]).size).toBe(3);
});
it("changes every shift of a task at once, or one of them", () => {
  const b = toBoard(lists);
  let rows = patchRow(b.rows, uuid(1), { weight: 2 });
  rows = patchRow(rows, uuid(1), { evidence_required: true }, "afternoon");
  const [m, a] = changedLists({ ...b, rows });
  expect(m!.items[0]).toMatchObject({ weight: 2, evidence_required: false });
  expect(a!.items[1]).toMatchObject({ weight: 2, evidence_required: true });
});
it("takes a pasted list, skips what is there, and will not save a task without a shift", () => {
  const b = toBoard(lists);
  const r = addLines(b.rows, "1. Thử nước dừa\n\n- BẬT NHẠC\nThử nước dừa\n2 âu kem mặn");
  expect(r.rows.slice(0, 2).map((x) => x.proto.label)).toEqual(["Thử nước dừa", "2 âu kem mặn"]);
  expect(r.skipped).toEqual(["BẬT NHẠC", "Thử nước dừa"]);
  expect(boardProblem({ ...b, rows: r.rows })?.text).toContain("chưa chọn ca");
  // Ticked and unticked again, a new task still has no shift.
  const id = r.rows[0]!.id;
  let rows = toggleSlot({ ...b, rows: r.rows }, id, "morning");
  rows = toggleSlot({ ...b, rows }, id, "morning");
  expect(boardProblem({ ...b, rows })?.id).toBe(id);
});
it("removes a saved task only on save, a new one at once, and never the last one of a shift", () => {
  const b = toBoard(lists);
  const rows = removeRow(b, uuid(1));
  expect(rows).toHaveLength(4);
  expect(labels(changedLists({ ...b, rows }))).toEqual([
    ["morning", ["Quét sân"]],
    ["afternoon", ["Lau kính"]],
  ]);
  const added = addLines(b.rows, "Mới").rows;
  expect(removeRow({ ...b, rows: added }, added[0]!.id)).toHaveLength(4);
  expect(boardProblem({ ...b, rows: removeRow(b, uuid(5)) })?.text).toMatch(/Ca tối phải còn/);
});

beforeEach(() => {
  sessionStorage.clear();
  save.mockClear();
  list.mockResolvedValue({ templates: lists });
});
const show = () =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <TaskBoard storeId={store} />
    </QueryClientProvider>,
  );
const tap = (group: string, name: string) =>
  fireEvent.click(within(screen.getByRole("group", { name: group })).getByRole("button", { name }));

it("one tap per shift and level, one save for all lists, and unsaved work survives a reload", async () => {
  const first = show();
  await screen.findByText("Quét sân");
  expect(screen.queryByRole("button", { name: "Lưu" })).toBeNull();
  tap("Ca của Quét sân", "Tối");
  tap("Mức của Quét sân", "Nặng");
  first.unmount();
  show();
  await screen.findByText("Chưa lưu: ca sáng, ca tối.");
  fireEvent.click(screen.getByRole("button", { name: "Lưu" }));
  await waitFor(() => expect(save).toHaveBeenCalled());
  const sent = save.mock.calls[0]![0].data;
  expect(boardInput.safeParse(sent).success).toBe(true);
  expect(sent.templates.map((t) => [t.id, t.version, t.items.length])).toEqual([
    [uuid(100), 1, 2],
    [uuid(102), 3, 2],
  ]);
  await waitFor(() => expect(sessionStorage.length).toBe(0));
});
it("does not save over a list that was changed elsewhere", async () => {
  const first = show();
  await screen.findByText("Quét sân");
  tap("Mức của Quét sân", "Nhẹ");
  first.unmount();
  list.mockResolvedValue({ templates: lists.map((t) => ({ ...t, version: t.version + 1 })) });
  show();
  await screen.findByText(/đã được sửa ở chỗ khác/);
  expect(screen.getByRole<HTMLButtonElement>("button", { name: "Lưu" }).disabled).toBe(true);
});
