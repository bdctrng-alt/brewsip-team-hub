import { expect, it } from "vitest";
import { fail } from "@/lib/db-error";

it("points to the tab by its new name", () => {
  const message = "Còn 2 lượt chấm công chưa được duyệt. Vào Lịch làm → Chấm công để duyệt.";
  expect(() => fail({ message }, "Không lưu được.")).toThrow("Vào Lịch làm → Duyệt công để duyệt.");
});
