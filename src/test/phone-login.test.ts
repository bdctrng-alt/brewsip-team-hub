import { describe, expect, it } from "vitest";
import {
  displayLogin,
  isPhoneLogin,
  loginIdentifier,
  mustChangePassword,
  normalizePhone,
} from "@/lib/phone-login";

describe("phone login", () => {
  it("normalizes Vietnamese phone numbers like the database (SQL 21)", () => {
    expect(normalizePhone("0912 345 678")).toBe("0912345678");
    expect(normalizePhone("0912.345.678")).toBe("0912345678");
    expect(normalizePhone("+84 912 345 678")).toBe("0912345678");
    expect(normalizePhone("84912345678")).toBe("0912345678");
    expect(normalizePhone("091234567")).toBe("");
    expect(normalizePhone("a@b.vn")).toBe("");
  });
  it("turns a typed phone into the placeholder login and leaves emails alone", () => {
    expect(loginIdentifier(" 0912345678 ")).toBe("0912345678@sdt.brewsip.invalid");
    expect(loginIdentifier(" Trung@Example.com ")).toBe("Trung@Example.com");
  });
  it("shows phone logins as the phone number", () => {
    expect(isPhoneLogin("0912345678@sdt.brewsip.invalid")).toBe(true);
    expect(displayLogin("0912345678@sdt.brewsip.invalid")).toBe("0912345678");
    expect(displayLogin("a@b.vn")).toBe("a@b.vn");
    expect(displayLogin(null)).toBe("");
  });
  it("reads the temporary-password mark only from app_metadata", () => {
    expect(mustChangePassword({ app_metadata: { must_change_password: true } })).toBe(true);
    expect(mustChangePassword({ app_metadata: {} })).toBe(false);
    expect(mustChangePassword(null)).toBe(false);
  });
});
