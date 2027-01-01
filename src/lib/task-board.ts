import { z } from "zod";
import { SLOTS, sameLabel, slotKeys, slotOf, type Slot } from "./checklist";
import { itemSchema, type ChecklistItem, type Template } from "./operations";

/**
 * Every task of a store once, with the shifts it belongs to (Owner 2027-01-01: "tất cả các đầu việc hiện ra, tao xếp nó
 * vào ca nào"). The lists stay one per shift in the database; the board only edits them together.
 */
export type Cells = Partial<Record<Slot, ChecklistItem>>;
export type Row = {
  id: string;
  /** What a shift gets when it is ticked and never had the task. */
  proto: ChecklistItem;
  cells: Cells;
  /** Taken out and not saved yet: ticking the shift again brings back exactly what it had. */
  off: Cells;
};
export type Board = { base: Template[]; rows: Row[] };

/** The list in use of each shift; with two on for one shift, the newest. */
export function listOf(base: Template[], slot: Slot) {
  return base.find((t) => t.is_active && slotOf(t) === slot);
}
export function toBoard(base: Template[]): Board {
  const rows = new Map<string, Row>();
  for (const slot of slotKeys)
    for (const item of listOf(base, slot)?.items ?? []) {
      // The same name twice in one shift is two tasks.
      let key = sameLabel(item.label);
      while (rows.get(key)?.cells[slot]) key += " +";
      const row = rows.get(key) ?? { id: item.id, proto: item, cells: {}, off: {} };
      row.cells[slot] = item;
      rows.set(key, row);
    }
  return { base, rows: [...rows.values()] };
}
const edit = (rows: Row[], id: string, f: (r: Row) => Row) =>
  rows.map((r) => (r.id === id ? f(r) : r));
const each = (cells: Cells, f: (i: ChecklistItem, s: Slot) => ChecklistItem): Cells =>
  Object.fromEntries(slotKeys.flatMap((s) => (cells[s] ? [[s, f(cells[s], s)]] : [])));

/** The same change for every shift of the task, or for one. */
export function patchRow(rows: Row[], id: string, patch: Partial<ChecklistItem>, only?: Slot) {
  const change = (i: ChecklistItem, s: Slot) => (!only || s === only ? { ...i, ...patch } : i);
  return edit(rows, id, (r) => ({
    ...r,
    proto: only ? r.proto : { ...r.proto, ...patch },
    cells: each(r.cells, change),
    off: each(r.off, change),
  }));
}
const stored = (base: Template[], item: ChecklistItem) =>
  base.some((t) => t.items.some((i) => i.id === item.id));
export function toggleSlot({ base, rows }: Board, id: string, slot: Slot) {
  return edit(rows, id, (r) => {
    const { [slot]: on, ...cells } = r.cells;
    if (on) return { ...r, cells, off: stored(base, on) ? { ...r.off, [slot]: on } : r.off };
    const { [slot]: had, ...off } = r.off;
    if (had) return { ...r, cells: { ...cells, [slot]: had }, off };
    // The person and the hour belong to one shift. Nobody comes before ca sáng, so it has no "không cho làm trước".
    const {
      assignee: _,
      open_from: __,
      time: ___,
      no_early,
      ...rest
    } = Object.values(r.cells)[0] ?? r.proto;
    const item = {
      ...rest,
      ...(no_early && slot !== "morning" ? { no_early } : {}),
      id: crypto.randomUUID(),
    };
    return { ...r, cells: { ...cells, [slot]: item }, off };
  });
}
/** Out of every shift. A task that was never saved goes at once; the others wait for the save, so it can be undone. */
export function removeRow(board: Board, id: string) {
  const rows = slotKeys.reduce(
    (rows, s) =>
      rows.find((r) => r.id === id)?.cells[s] ? toggleSlot({ ...board, rows }, id, s) : rows,
    board.rows,
  );
  return rows.filter((r) => r.id !== id || Object.keys(r.off).length);
}
/** One task per line. A name already on the board is not added again. */
export function addLines(rows: Row[], text: string) {
  const known = new Set(rows.map((r) => sameLabel(r.proto.label)));
  const added: Row[] = [];
  const skipped: string[] = [];
  for (const line of text.split("\n")) {
    // A pasted list often has "1." or "-" in front.
    const label = line
      .replace(/^\s*(?:[-–•*]|\d{1,2}[.)])\s+/, "")
      .trim()
      .slice(0, 500);
    if (!label) continue;
    if (known.has(sameLabel(label))) {
      skipped.push(label);
      continue;
    }
    known.add(sameLabel(label));
    const id = crypto.randomUUID();
    const proto = { id, label, required: true, evidence_required: false };
    added.push({ id, proto, cells: {}, off: {} });
  }
  return { rows: [...added, ...rows], added: added.length, skipped };
}
/** The one value all shifts of the task share, or undefined when they differ. */
export function shared<T>(row: Row, get: (i: ChecklistItem) => T): T | undefined {
  const values = Object.values(row.cells).map(get);
  const first = values.length ? values[0] : get(row.proto);
  return values.every((v) => JSON.stringify(v) === JSON.stringify(first)) ? first : undefined;
}

export const boardInput = z.object({
  store_id: z.uuid(),
  templates: z
    .array(
      z.object({
        id: z.uuid(),
        version: z.number().int().positive(),
        items: z.array(itemSchema).min(1).max(100),
      }),
    )
    .min(1)
    .max(3),
});
export type BoardInput = z.infer<typeof boardInput>;

/** The lists that changed. Tasks keep their place, new ones go to the end of the shift. */
export function changedLists({ base, rows }: Board): Template[] {
  return slotKeys.flatMap((slot) => {
    const t = listOf(base, slot);
    if (!t) return [];
    const now = new Map(
      rows.flatMap((r) => (r.cells[slot] ? [[r.cells[slot].id, r.cells[slot]]] : [])),
    );
    const kept = t.items.flatMap((i) => now.get(i.id) ?? []);
    const had = new Set(t.items.map((i) => i.id));
    const items = [...kept, ...[...now.values()].filter((i) => !had.has(i.id))];
    return JSON.stringify(items) === JSON.stringify(t.items) ? [] : [{ ...t, items }];
  });
}
/** What still stops the board from being saved, in the words of the screen. */
export function boardProblem({ base, rows }: Board) {
  const unnamed = rows.find((r) => !r.proto.label.trim());
  if (unnamed) return { id: unnamed.id, text: "Có việc chưa có tên." };
  const loose = rows.find((r) => !Object.keys(r.cells).length && !Object.keys(r.off).length);
  if (loose) return { id: loose.id, text: `“${loose.proto.label}” chưa chọn ca nào.` };
  for (const t of changedLists({ base, rows })) {
    const name = SLOTS[slotOf(t)];
    if (!t.items.length) return { text: `${name} phải còn ít nhất một việc.` };
    if (t.items.length > 100) return { text: `${name} có quá 100 việc.` };
  }
  return null;
}
