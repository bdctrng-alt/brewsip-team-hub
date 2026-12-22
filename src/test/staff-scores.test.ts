import { describe, expect, it } from "vitest";
import { scoreKey, scoreTone, staffScores } from "@/lib/mykpi";
import type { StoreBonus } from "@/lib/bonus-sheet";

const bands = [
  { min: 95, coef: 1 },
  { min: 60, coef: 0.6 },
];
const person = (id: string, kpi: number, checklist: number | null) => ({
  employee_id: id,
  kpi_score: kpi,
  checklist_score: checklist,
  coef: 0, // no hours entered yet
});
const store = (over: object) =>
  ({
    store_id: "s1",
    store_name: "TP",
    view: "full",
    sheet: null,
    live: null,
    ...over,
  }) as unknown as StoreBonus;

describe("scores in the staff list", () => {
  it("colours by the score even when hours are not entered yet", () => {
    const r = staffScores([
      store({
        live: {
          settings: { coef_bands: bands },
          people: [
            person("a", 98, 98),
            person("b", 70, 80),
            person("c", 40, 40),
            person("d", 100, null),
          ],
        },
      }),
    ]);
    const tone = (id: string) => scoreTone(r[scoreKey("s1", id)]!);
    expect([tone("a"), tone("b"), tone("c")]).toEqual(["good", "warn", "bad"]);
    expect(r[scoreKey("s1", "d")]!.has_checklist).toBe(false);
  });
  it("uses the sent sheet when there is no live one, and nothing for a self-only view", () => {
    const sheet = { settings: { coef_bands: bands }, lines: [person("a", 90, 90)] };
    expect(staffScores([store({ sheet })])[scoreKey("s1", "a")]!.score).toBe(90);
    expect(staffScores([store({ sheet, view: "self" })])).toEqual({});
  });
});
