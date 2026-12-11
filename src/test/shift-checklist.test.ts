import { beforeEach, describe, expect, it, vi } from "vitest";
const caller = vi.hoisted(() => vi.fn());
vi.mock("@/lib/v1.server", () => ({ v1Caller: caller }));
import { startDayRuns, writeRunInfo } from "@/lib/operations.server";
import { isoWeekday, itemsForDate, templateInput, weekdayText } from "@/lib/operations";
const store = "67b75b42-99e8-40f2-91f2-22dca56a7e19",
  id = "7eb9b03f-9faa-44b3-ad41-de6d5eb3d640";
type Mock = ReturnType<typeof vi.fn>;
let responses: unknown[];
let chain: Record<string, Mock>;
let role = "shift_leader";
beforeEach(() => {
  responses = [];
  role = "shift_leader";
  chain = {};
  for (const m of ["select", "eq", "match", "insert", "update", "order"])
    chain[m] = vi.fn(() => chain);
  chain["single"] = vi.fn(async () => responses.shift());
  chain["maybeSingle"] = vi.fn(async () => responses.shift());
  chain["then"] = vi.fn((resolve: (v: unknown) => unknown) =>
    Promise.resolve(responses.shift()).then(resolve),
  );
  const client = { rpc: vi.fn(async () => ({ data: 2, error: null })), from: vi.fn(() => chain) };
  caller.mockImplementation(async () => ({
    supabase: client,
    access: {
      userId: id,
      active: true,
      owner: false,
      stores: [{ id: store, is_active: true, store_name: "Test" }],
      storeRoles: [{ store_id: store, role, can_view_compensation: false }],
    },
  }));
});
describe("Shift checklists (SQL 13)", () => {
  it("weekday helpers match Postgres isodow", () => {
    expect(isoWeekday("2026-12-14")).toBe(1); // Monday
    expect(isoWeekday("2026-12-13")).toBe(7); // Sunday
    const items = [
      { id: "a", weekdays: undefined },
      { id: "b", weekdays: [1, 4] },
      { id: "c", weekdays: [2, 5] },
    ];
    expect(itemsForDate(items, "2026-12-14").map((i) => i.id)).toEqual(["a", "b"]);
    expect(itemsForDate(items, "2026-12-15").map((i) => i.id)).toEqual(["a", "c"]);
    expect(weekdayText([1, 4])).toBe("T2, T5");
    expect(weekdayText([])).toBe("");
  });
  it("template items accept optional time and weekdays, refuse bad weekdays", () => {
    const base = { store_id: store, name: "Ca chiều", kind: "shift", is_active: true };
    const item = { id, label: "Lau kính", required: true, evidence_required: false };
    expect(
      templateInput.safeParse({ ...base, items: [{ ...item, time: "16h", weekdays: [1, 4] }] })
        .success,
    ).toBe(true);
    expect(templateInput.safeParse({ ...base, items: [item] }).success).toBe(true);
    expect(templateInput.safeParse({ ...base, items: [{ ...item, weekdays: [8] }] }).success).toBe(
      false,
    );
  });
  it("open whole day starts one shared run per active shift template", async () => {
    responses.push(
      {
        data: [
          { id: "t1", name: "Ca sáng" },
          { id: "t2", name: "Ca chiều" },
        ],
        error: null,
      },
      { data: { store_id: store, kind: "shift" }, error: null },
      { data: { id: "r1" }, error: null },
      { data: { store_id: store, kind: "shift" }, error: null },
      { data: null, error: null },
      { data: { id: "r2" }, error: null },
    );
    expect(await startDayRuns({ store_id: store, run_date: "2026-12-14" })).toEqual({ count: 2 });
    expect(chain["match"]).toHaveBeenCalledWith({
      store_id: store,
      run_date: "2026-12-14",
      shift: "Ca chiều",
      kind: "shift",
    });
  });
  it("open whole day explains when no shift template exists", async () => {
    responses.push({ data: [], error: null });
    await expect(startDayRuns({ store_id: store, run_date: "2026-12-14" })).rejects.toThrow(
      "Ca làm việc",
    );
  });
  it("busy/note only on an open run", async () => {
    responses.push({ data: { store_id: store, status: "completed" }, error: null });
    await expect(writeRunInfo({ id, busy: true, note: "x" })).rejects.toThrow("đã hoàn thành");
    responses.push(
      { data: { store_id: store, status: "open" }, error: null },
      { data: { id }, error: null },
    );
    expect(await writeRunInfo({ id, busy: true, note: "" })).toEqual({ saved: true });
    expect(chain["update"]).toHaveBeenCalledWith({ busy: true, note: null });
  });
});
