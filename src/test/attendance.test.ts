import { describe, expect, it } from "vitest";
import { fixInput, hoursText, punchInput, qrLink, vnIso, vnTime } from "@/lib/attendance";

const id = "54e7b1bc-f6f9-496b-9cab-fd12bb207316";
describe("chấm công QR", () => {
  it("mã QR đúng dạng mới được gửi đi", () => {
    expect(
      punchInput.safeParse({ code: `${id}.59012345.0123456789abcdef`, action: "in" }).success,
    ).toBe(true);
    expect(punchInput.safeParse({ code: "abc", action: "in" }).success).toBe(false);
    expect(punchInput.safeParse({ code: `${id}.1.0123456789abcdef`, action: "x" }).success).toBe(
      false,
    );
  });
  it("QR mở thẳng trang Chấm công", () => {
    expect(qrLink("https://app.example", "a.b.c")).toBe("https://app.example/cham-cong?c=a.b.c");
  });
  it("giờ Hà Nội", () => {
    expect(vnIso("2026-12-21", "07:05")).toBe("2026-12-21T07:05:00+07:00");
    expect(vnTime("2026-12-21T00:05:00Z")).toBe("07:05");
    expect(hoursText(285)).toBe("4 giờ 45 phút");
    expect(hoursText(300)).toBe("5 giờ");
  });
  it("sửa chấm công cần lý do và giờ ra sau giờ vào", () => {
    const base = { record: id, assignment: null, store: id, employee: null, date: null };
    const ok = {
      ...base,
      check_in: "2026-12-21T07:05:00+07:00",
      check_out: "2026-12-21T12:00:00+07:00",
      reason: "quên bấm",
    };
    expect(fixInput.safeParse(ok).success).toBe(true);
    expect(fixInput.safeParse({ ...ok, reason: " " }).success).toBe(false);
    expect(fixInput.safeParse({ ...ok, check_out: "2026-12-21T06:00:00+07:00" }).success).toBe(
      false,
    );
  });
});
