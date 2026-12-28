import { expect, it } from "vitest";
import {
  mistakeEffect,
  mistakeResult,
  ownedUp,
  type Mistake,
  type MistakesData,
} from "@/lib/customer-mistake";

const data = {
  points: { self: 3, manager: 5, customer: 10 },
  self_free: 2,
  shift_bonus: 50000,
  can_manage: true,
} as MistakesData;

it("says what each choice costs before it is saved", () => {
  expect(mistakeEffect("self", data)).toContain("2 lần đầu trong tháng không trừ điểm");
  expect(mistakeEffect("self", data, 1)).toMatch(/^Không trừ điểm.*lần tự báo thứ 2/);
  expect(mistakeEffect("self", data, 2)).toMatch(/lần tự báo thứ 3 trong tháng nên trừ 3 điểm/);
  expect(mistakeEffect("self", { ...data, points: { ...data.points, self: null } }, 5)).toBe(
    "Không trừ điểm, vẫn được thưởng ca.",
  );
  expect(mistakeEffect("customer", data)).toMatch(/^Trừ 10 điểm và mất thưởng ca 50\.000đ của ca/);
  expect(mistakeEffect("manager", { ...data, can_manage: false })).toContain(
    "sau khi quản lý duyệt",
  );
  expect(
    mistakeEffect("manager", { ...data, points: { ...data.points, manager: null } }),
  ).toContain("chưa bật");
});

it("only an approved report takes points", () => {
  expect(mistakeResult({ found_by: "self", status: null, points: null })).toBe("Không trừ điểm");
  expect(mistakeResult({ found_by: "self", status: "approved", points: 3 })).toContain("3 điểm");
  expect(mistakeResult({ found_by: "manager", status: "approved", points: 5 })).toContain("5 điểm");
  expect(mistakeResult({ found_by: "manager", status: "pending", points: 5 })).toContain(
    "chưa trừ",
  );
  expect(mistakeResult({ found_by: "customer", status: "rejected", points: 10 })).toBe(
    "Không trừ điểm",
  );
});

it("finds the person's own report of the same mistake only", () => {
  const m = {
    employee_id: "a",
    date: "2026-12-28",
    slot: "morning",
    kind: "missing",
    found_by: "self",
  } as Mistake;
  const f = { employee: "a", date: "2026-12-28", slot: "morning", kind: "missing" };
  expect(ownedUp([m], f)).toBe(m);
  expect(ownedUp([m], { ...f, slot: "evening" })).toBeUndefined();
  expect(ownedUp([{ ...m, found_by: "manager" }], f)).toBeUndefined();
});
