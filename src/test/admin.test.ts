import { describe, expect, it } from "vitest";
import {
  accountState,
  assignableStore,
  canResend,
  compensationFlagAllowed,
  ownerRevocable,
  selfChange,
  storeInput,
} from "@/lib/admin";
import {
  isStagingTarget,
  projectRef,
  tokenIssuedByStaging,
  resolveTarget,
  PRODUCTION_URL,
} from "@/lib/access";
import { isProductionServiceKey } from "@/lib/admin.server";

const jwt = (iss: string) => `x.${btoa(JSON.stringify({ iss })).replace(/=+$/, "")}.y`;
describe("Staging target is exact", () => {
  it("accepts only the Staging ref", () => {
    expect(projectRef("https://tosgmbcoylnkkktkqtwp.supabase.co")).toBe("tosgmbcoylnkkktkqtwp");
    expect(isStagingTarget("https://aisvhznkfeyvwtzeekzp.supabase.co", "sb_publishable_x")).toBe(
      false,
    );
    expect(
      isStagingTarget("https://tosgmbcoylnkkktkqtwp.supabase.co.evil.com", "sb_publishable_x"),
    ).toBe(false);
  });
  it("refuses Production-issued tokens", () => {
    expect(tokenIssuedByStaging(jwt("https://tosgmbcoylnkkktkqtwp.supabase.co/auth/v1"))).toBe(
      true,
    );
    expect(tokenIssuedByStaging(jwt("https://aisvhznkfeyvwtzeekzp.supabase.co/auth/v1"))).toBe(
      false,
    );
    expect(tokenIssuedByStaging("garbage")).toBe(false);
  });
});
describe("Store rules", () => {
  it("normalizes and validates store codes", () => {
    expect(
      storeInput.parse({ store_code: " tp002 ", store_name: "A", address: "", is_active: true })
        .store_code,
    ).toBe("TP002");
    expect(
      storeInput.safeParse({ store_code: "TP 1", store_name: "A", address: "", is_active: true })
        .success,
    ).toBe(false);
  });
  it("inactive stores take no new assignments", () => {
    expect(assignableStore({ is_active: false })).toBe(false);
    expect(assignableStore({ is_active: true })).toBe(true);
  });
});
describe("Account and role rules", () => {
  const base = { user_id: null, employee_id: "e", invitation: null, is_active: null };
  it("distinguishes profile without login from linked login", () => {
    expect(accountState(base)).toBe("no_account");
    expect(accountState({ ...base, user_id: "u", is_active: true })).toBe("active");
    expect(accountState({ ...base, user_id: "u", is_active: false })).toBe("locked");
    expect(accountState({ ...base, user_id: "u", employee_id: null, is_active: true })).toBe(
      "unlinked_account",
    );
    expect(
      accountState({ ...base, invitation: { id: "i", status: "link_failed", sent_at: null } }),
    ).toBe("link_failed");
  });
  it("accepted or cancelled invitations are never resent", () => {
    expect(canResend("accepted")).toBe(false);
    expect(canResend("cancelled")).toBe(false);
    expect(canResend("sent")).toBe(true);
  });
  it("compensation flag is Manager-only", () => {
    expect(compensationFlagAllowed("shift_leader", true)).toBe(false);
    expect(compensationFlagAllowed("manager", true)).toBe(true);
    expect(compensationFlagAllowed(null, false)).toBe(true);
  });
  it("no self change and last owner kept", () => {
    expect(selfChange("a", "a")).toBe(true);
    expect(ownerRevocable(1, true)).toBe(false);
    expect(ownerRevocable(2, true)).toBe(true);
  });
});
describe("database is chosen from the session issuer", () => {
  const tok = (iss: string) => `a.${btoa(JSON.stringify({ iss }))}.b`;
  const staging = { url: "https://tosgmbcoylnkkktkqtwp.supabase.co", key: "sb_publishable_s" };
  it("Production session → Production only", () => {
    expect(resolveTarget(tok(`${PRODUCTION_URL}/auth/v1`), staging)?.url).toBe(PRODUCTION_URL);
    expect(
      resolveTarget(tok(`${PRODUCTION_URL}/auth/v1`), { url: undefined, key: undefined })?.name,
    ).toBe("production");
  });
  it("Staging session → Staging only, and only with valid config", () => {
    expect(
      resolveTarget(tok("https://tosgmbcoylnkkktkqtwp.supabase.co/auth/v1"), staging)?.name,
    ).toBe("staging");
    expect(
      resolveTarget(tok("https://tosgmbcoylnkkktkqtwp.supabase.co/auth/v1"), {
        url: PRODUCTION_URL,
        key: "sb_publishable_s",
      }),
    ).toBeNull();
  });
  it("unknown or broken tokens → nothing", () => {
    expect(resolveTarget(tok("https://x.supabase.co/auth/v1"), staging)).toBeNull();
    expect(resolveTarget("garbage", staging)).toBeNull();
  });
  it("Production service key must be a secret key for Production", () => {
    const jwt = (p: object) => `h.${btoa(JSON.stringify(p))}.s`;
    expect(isProductionServiceKey("sb_secret_x")).toBe(true);
    expect(isProductionServiceKey(jwt({ role: "service_role", ref: "aisvhznkfeyvwtzeekzp" }))).toBe(
      true,
    );
    expect(isProductionServiceKey(jwt({ role: "service_role", ref: "tosgmbcoylnkkktkqtwp" }))).toBe(
      false,
    );
    expect(isProductionServiceKey(jwt({ role: "anon", ref: "aisvhznkfeyvwtzeekzp" }))).toBe(false);
    expect(isProductionServiceKey("sb_publishable_x")).toBe(false);
    expect(isProductionServiceKey(undefined)).toBe(false);
  });
});
