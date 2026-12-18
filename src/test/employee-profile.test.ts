import { describe, expect, it } from "vitest";
import { formatDay, historyText } from "@/lib/employee-labels";

describe("employee profile wording", () => {
  it("shows dates as dd/mm/yyyy and blanks as not entered", () => {
    expect(formatDay("2001-02-03")).toBe("03/02/2001");
    expect(formatDay("")).toBe("Chưa nhập");
    expect(formatDay(null)).toBe("Chưa nhập");
  });
  it("describes history in plain Vietnamese, never INSERT/active", () => {
    expect(historyText({ action: "INSERT", old_status: null, new_status: "active" })).toBe(
      "Tạo hồ sơ · Đang làm",
    );
    expect(historyText({ action: "UPDATE", old_status: "active", new_status: "resigned" })).toBe(
      "Đổi trạng thái: Đang làm → Đã nghỉ việc",
    );
    expect(historyText({ action: "UPDATE", old_status: "active", new_status: "active" })).toBe(
      "Cập nhật thông tin hồ sơ",
    );
  });
});
