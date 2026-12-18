import { describe, expect, it } from "vitest";
import { authError, passwordError } from "@/lib/auth";
describe("Password recovery validation", () => {
  it("requires at least eight characters", () => {
    expect(passwordError("short", "short")).not.toBe("");
  });
  it("requires confirmation to match", () => {
    expect(passwordError("strong-pass", "different-pass")).not.toBe("");
  });
  it("accepts matching passwords of eight characters", () => {
    expect(passwordError("abcdefgh", "abcdefgh")).toBe("");
  });
  it("does not expose provider details", () => {
    expect(authError("invalid_credentials")).toBe("Số điện thoại/email hoặc mật khẩu không đúng.");
  });
});
