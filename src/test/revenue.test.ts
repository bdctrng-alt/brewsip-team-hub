import { beforeEach, describe, expect, it, vi } from "vitest";
const caller = vi.hoisted(() => vi.fn());
vi.mock("@/lib/v1.server", () => ({ v1Caller: caller }));
import { decideSplit, decideTarget, readMonth, saveSplit, setTarget } from "@/lib/revenue.server";
import { decisionInput, dots, reachedTier, splitInput, targetInput } from "@/lib/revenue";

const store = "67b75b42-99e8-40f2-91f2-22dca56a7e19",
  id = "7eb9b03f-9faa-44b3-ad41-de6d5eb3d640";
const tiers = [
  { percent: 90, pool: 1_000_000 },
  { percent: 100, pool: 2_000_000 },
  { percent: 120, pool: 3_000_000 },
];
let rpc: ReturnType<typeof vi.fn>;
let calls: Record<string, unknown>;
let contract = 8;
beforeEach(() => {
  calls = {};
  contract = 8;
  rpc = vi.fn(async (name: string, args?: unknown) => {
    calls[name] = args;
    return name === "brewsip_kpi_contract"
      ? { data: contract, error: null }
      : { data: [], error: null };
  });
  caller.mockResolvedValue({ supabase: { rpc }, access: { owner: false } });
});

describe("revenue tiers", () => {
  it("shows money with dots between thousands", () => {
    expect(dots("300000000")).toBe("300.000.000");
    expect(dots("300.000.0001")).toBe("3.000.000.001");
    expect(dots("")).toBe("");
  });
  it("picks the highest tier reached", () => {
    expect(reachedTier(100_000_000, 105_000_000, tiers)).toEqual({
      percent_achieved: 105,
      tier: tiers[1],
      pool: 2_000_000,
    });
    expect(reachedTier(100_000_000, 80_000_000, tiers)?.pool).toBe(0);
    expect(reachedTier(100_000_000, null, tiers)).toBeNull();
  });
  it("validates targets, tiers and decisions", () => {
    expect(targetInput.safeParse({ store, month: "2026-12", target: 1, tiers }).success).toBe(true);
    expect(targetInput.safeParse({ store, month: "2026-13", target: 1, tiers }).success).toBe(
      false,
    );
    expect(targetInput.safeParse({ store, month: "2026-12", target: 0, tiers }).success).toBe(
      false,
    );
    expect(
      targetInput.safeParse({
        store,
        month: "2026-12",
        target: 1,
        tiers: [tiers[0], tiers[0]],
      }).success,
    ).toBe(false);
    expect(decisionInput.safeParse({ id, action: "reject", note: "" }).success).toBe(false);
    expect(
      splitInput.safeParse({
        id,
        submit: true,
        shares: [{ employee_id: id, amount: -1, note: "" }],
      }).success,
    ).toBe(false);
  });
});

describe("revenue server", () => {
  it("stays locked until SQL 14 is applied", async () => {
    contract = 6;
    await expect(readMonth({ month: "2026-12" })).rejects.toThrow(/đang được cập nhật/);
  });
  it("passes the month and store to the database", async () => {
    await readMonth({ month: "2026-12", store });
    expect(calls["brewsip_kpi_month"]).toEqual({ _month: "2026-12", _store: store });
  });
  it("sends targets and splits through the guarded RPCs", async () => {
    await setTarget({ store, month: "2026-12", target: 100, tiers, submit: true });
    expect(calls["brewsip_kpi_set_target"]).toEqual({
      _store: store,
      _month: "2026-12",
      _target: 100,
      _tiers: tiers,
      _submit: true,
    });
    await saveSplit({ id, submit: true, shares: [{ employee_id: id, amount: 5, note: "" }] });
    expect(calls["brewsip_kpi_save_split"]).toMatchObject({ _id: id, _submit: true });
  });
  it("leaves approval rights to the database (Owner or delegated OP, never self)", async () => {
    rpc.mockImplementation(async (name: string) =>
      name === "brewsip_kpi_contract"
        ? { data: 8, error: null }
        : {
            data: null,
            error: { message: "Không được tự duyệt chỉ tiêu do chính mình đề xuất" },
          },
    );
    await expect(decideTarget({ id, action: "approve", note: "" })).rejects.toThrow(/tự duyệt/);
    await expect(decideSplit({ id, action: "approve", note: "" })).rejects.toThrow(/tự duyệt/);
  });
  it("keeps the database's Vietnamese message", async () => {
    rpc.mockImplementation(async (name: string) =>
      name === "brewsip_kpi_contract"
        ? { data: 8, error: null }
        : { data: null, error: { message: "Tổng chia (5) vượt quỹ thưởng (1)" } },
    );
    await expect(
      saveSplit({ id, submit: true, shares: [{ employee_id: id, amount: 5, note: "" }] }),
    ).rejects.toThrow("Tổng chia (5) vượt quỹ thưởng (1)");
  });
});
