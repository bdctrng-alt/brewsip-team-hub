import { beforeEach, describe, expect, it, vi } from "vitest";
const caller = vi.hoisted(() => vi.fn());
vi.mock("@/lib/v1.server", () => ({ v1Caller: caller }));
import { decideSplit, decideTarget, readMonth, saveSplit, setTarget } from "@/lib/revenue.server";
import {
  decisionInput,
  dots,
  million,
  progressLines,
  reachedTier,
  splitInput,
  targetInput,
  type MonthProgress,
} from "@/lib/revenue";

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

describe("month progress (Owner 2027-01-02)", () => {
  // Thái Phiên on 02/01/2027: 2 shifts approved on 01/01, 1 waiting, 3 triệu approved today.
  const jan: MonthProgress = {
    actual: 5_912_000,
    source: "shifts",
    as_of: "2027-01-02",
    days_in_month: 31,
    days_elapsed: 1,
    days_left: 30,
    plan_per_day: 8_064_516,
    plan_to_date: 8_064_516,
    done_to_date: 2_912_000,
    progress_percent: 36.1,
    ahead_by: -5_152_516,
    month_percent: 2.4,
    need_per_day: 8_136_267,
    next_tier: { percent: 92, pool: 500_000, revenue: 230_000_000 },
    to_next_tier: 224_088_000,
    pending: 2_846_500,
    pending_count: 1,
  };
  it("writes millions the Vietnamese way", () => {
    expect(million(5_152_516)).toBe("5,2 triệu");
    expect(million(250_000_000)).toBe("250 triệu");
    expect(million(900_000)).toBe("900.000 đ");
  });
  it("leads with the progress against the plan to yesterday", () => {
    const l = progressLines(jan, 250_000_000, "2027-01");
    expect(l.main).toBe("Tiến độ đến hết hôm qua: 36,1%, chậm 5,2 triệu so với kế hoạch.");
    expect(l.done).toBe("5.912.000 đ trên 250.000.000 đ (2,4% cả tháng)");
    expect(l.perDay).toBe("khoảng 8,1 triệu để đạt 250 triệu");
    expect(l.tier).toBe("92% (230 triệu), còn thiếu 224,1 triệu");
    expect(l.note).toBe("Chỉ tính các ca đã duyệt. 1 ca đang chờ duyệt (2.846.500 đ).");
  });
  it("says ahead, first day and whole month plainly", () => {
    expect(
      progressLines(
        { ...jan, ahead_by: 3_000_000, progress_percent: 137.2 },
        250_000_000,
        "2027-01",
      ).main,
    ).toBe("Tiến độ đến hết hôm qua: 137,2%, nhanh 3 triệu so với kế hoạch.");
    expect(
      progressLines(
        { ...jan, days_elapsed: 0, plan_to_date: 0, progress_percent: null, ahead_by: null },
        250_000_000,
        "2027-01",
      ).main,
    ).toMatch(/Tháng mới bắt đầu/);
    const dec = progressLines(
      { ...jan, days_left: 0, month_percent: 92.5, source: "manual", pending_count: 0 },
      200_000_000,
      "2026-12",
    );
    expect(dec.main).toBe("Cả tháng đạt 92,5% mục tiêu.");
    expect(dec.perDay).toBeNull();
    expect(dec.note).toBe("Doanh thu do Quản lý nhập tay.");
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
