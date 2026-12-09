import { describe, expect, it, vi } from "vitest";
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

describe("invite flag lifecycle", () => {
  async function load(url: string) {
    window.history.replaceState(null, "", url);
    vi.resetModules();
    return import("@/lib/supabase-access");
  }
  it("keeps only a flag across reload, never tokens, and clears it", async () => {
    sessionStorage.clear();
    let m = await load("/#access_token=secretA&refresh_token=secretB&type=invite");
    expect(m.captureAuthLink()).toBe("invite");
    expect(JSON.stringify({ ...sessionStorage })).not.toContain("secret");
    m = await load("/"); // reload after the SDK cleared the hash
    expect(m.captureAuthLink()).toBeNull();
    expect(m.hasPendingInvite()).toBe(true);
    m.clearPendingInvite();
    expect(m.hasPendingInvite()).toBe(false);
  });
  it("a recovery link clears a stale invite flag", async () => {
    sessionStorage.setItem("brewsip.invite-pending", "1");
    const m = await load("/#access_token=a&refresh_token=b&type=recovery");
    expect(m.captureAuthLink()).toBe("recovery");
    expect(m.hasPendingInvite()).toBe(false);
  });
  it("a forged link without tokens sets no flag", async () => {
    sessionStorage.clear();
    const m = await load("/#type=invite");
    expect(m.captureAuthLink()).toBeNull();
    expect(m.hasPendingInvite()).toBe(false);
  });
  it("verification times out instead of hanging", async () => {
    vi.resetModules();
    vi.doMock("@/integrations/supabase/client", () => ({
      supabase: { auth: { getUser: () => new Promise(() => {}) } },
    }));
    const m = await import("@/lib/supabase-access");
    await expect(m.getVerifiedUser(20)).resolves.toBeNull();
    vi.doUnmock("@/integrations/supabase/client");
  });
});
