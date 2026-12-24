import { expect, it } from "vitest";
import { isSaved } from "@/lib/saved-toast";

it("the 'Đã lưu.' notice shows for saves only", () => {
  expect([isSaved(""), isSaved({ ok: true }), isSaved({ saved: true })]).toEqual([
    true,
    true,
    true,
  ]);
  expect(
    [undefined, "Không lưu được.", { ok: false }, { saved: false }, { temp_password: "x" }].some(
      isSaved,
    ),
  ).toBe(false);
});
