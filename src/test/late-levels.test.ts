import { describe, expect, it } from "vitest";
import { lateAskedText, lateLevels } from "@/lib/attendance";

describe("mức đi muộn theo giờ nhắn (SQL 86)", () => {
  const c = { used: 2, limit: 5, short: 3, none: 5 };
  it("ghi rõ giờ nhắn và số điểm của từng mức", () => {
    const l = lateLevels("07:00", c);
    expect(l.map((x) => x.points)).toEqual([0, 3, 5]);
    expect(l[0]!.when).toContain("06:30");
    expect(l[0]!.note).toBe("lần thứ 3 trong 5 lần của tháng");
    expect(lateLevels("12:15", c)[1]!.when).toBe("nhắn sau 11:45, trước 12:15");
  });
  it("hết 5 lần thì xin trước cũng tính như xin gấp", () => {
    expect(lateLevels("07:00", { ...c, used: 4 })[0]!.points).toBe(0);
    expect(lateLevels("07:00", { ...c, used: 5 })[0]!.points).toBe(3);
  });
  it("lần đánh dấu cũ vẫn đọc được", () => {
    expect(lateAskedText({ late_status: "excused", late_asked: null })).toBe("có phép");
    expect(lateAskedText({ late_status: "unexcused", late_asked: "short" })).toBe("xin gấp");
  });
});
