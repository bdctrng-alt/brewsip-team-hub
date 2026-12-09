import { describe, expect, it } from "vitest";
import { parseAuthLink } from "@/lib/supabase-access";

describe("parseAuthLink", () => {
  it("recognises an invite link with both tokens", () => {
    expect(parseAuthLink("#access_token=a&refresh_token=b&type=invite")).toBe("invite");
  });
  it("keeps recovery separate from invite", () => {
    expect(parseAuthLink("#access_token=a&refresh_token=b&type=recovery")).toBe("recovery");
  });
  it("rejects links missing a token", () => {
    expect(parseAuthLink("#access_token=a&type=invite")).toBeNull();
    expect(parseAuthLink("#type=invite")).toBeNull();
  });
  it("rejects expired-link errors and other types", () => {
    expect(parseAuthLink("#error=access_denied&error_code=otp_expired")).toBeNull();
    expect(parseAuthLink("#access_token=a&refresh_token=b&type=signup")).toBeNull();
  });
});
