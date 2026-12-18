import { describe, expect, it } from "vitest";
import {
  advanceDecideInput,
  advanceRequestInput,
  lineTotal,
  parseMoney,
  payDecideInput,
  paySaveInput,
} from "@/lib/payroll";

const id = "54e7b1bc-f6f9-496b-9cab-fd12bb207316";
describe("bảng lương", () => {
  it("total = base + OT + meals + bonus + adjustment", () => {
    expect(
      lineTotal({
        base_pay: 3_000_000,
        ot_pay: 50_000,
        meal_pay: 75_000,
        bonus: 200_000,
        adjust: -100_000,
      }),
    ).toBe(3_225_000);
  });
  it("reads dotted money, negatives allowed", () => {
    expect(parseMoney("1.250.000")).toBe(1_250_000);
    expect(parseMoney("-200.000")).toBe(-200_000);
    expect(parseMoney("")).toBe(0);
  });
  it("an adjustment needs a reason", () => {
    const base = { store: id, month: "2026-12", submit: false };
    expect(
      paySaveInput.safeParse({
        ...base,
        adjust: [{ employee_id: id, adjust: -200000, reason: "" }],
      }).success,
    ).toBe(false);
    expect(
      paySaveInput.safeParse({
        ...base,
        adjust: [{ employee_id: id, adjust: -200000, reason: "tạm ứng" }],
      }).success,
    ).toBe(true);
    expect(
      paySaveInput.safeParse({ ...base, adjust: [{ employee_id: id, adjust: 0, reason: "" }] })
        .success,
    ).toBe(true);
  });
  it("asking for changes needs a note", () => {
    expect(payDecideInput.safeParse({ id, action: "request_changes", note: "" }).success).toBe(
      false,
    );
    expect(payDecideInput.safeParse({ id, action: "approve", note: "" }).success).toBe(true);
  });
});

describe("ứng lương", () => {
  it("approved advances are deducted from the total", () => {
    expect(
      lineTotal({
        base_pay: 3_000_000,
        ot_pay: 0,
        meal_pay: 0,
        bonus: 0,
        adjust: 0,
        advance: 1_000_000,
      }),
    ).toBe(2_000_000);
  });
  it("request needs at least 1.000 đ; refusal needs a note", () => {
    expect(advanceRequestInput.safeParse({ store: id, amount: 500, reason: "" }).success).toBe(
      false,
    );
    expect(
      advanceRequestInput.safeParse({ store: id, amount: 1_500_000, reason: "" }).success,
    ).toBe(true);
    expect(advanceDecideInput.safeParse({ id, approve: false, note: "" }).success).toBe(false);
    expect(advanceDecideInput.safeParse({ id, approve: true, note: "" }).success).toBe(true);
  });
});
