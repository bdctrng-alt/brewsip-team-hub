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
  const A = "user-a";
  const B = "user-b";
  it("binds the link to the verified user, survives reload, never stores tokens", async () => {
    sessionStorage.clear();
    localStorage.clear();
    let m = await load("/#access_token=secretA&refresh_token=secretB&type=invite");
    expect(m.captureAuthLink()).toBe("invite");
    expect(m.hasPendingInvite(A)).toBe(false); // not bound until getUser() names the user
    m.bindPendingInvite(A);
    m = await load("/"); // reload after the SDK cleared the hash
    expect(m.captureAuthLink()).toBeNull();
    expect(m.hasPendingInvite(A)).toBe(true);
    const stored = JSON.stringify({ ...localStorage, ...sessionStorage });
    expect(stored).not.toContain("secret");
  });
  it("is visible to another tab (shared localStorage) but only for that user", async () => {
    sessionStorage.clear(); // a second tab has its own empty sessionStorage
    const m = await load("/");
    expect(m.hasPendingInvite(A)).toBe(true);
    expect(m.hasPendingInvite(B)).toBe(false);
    expect(m.hasPendingInvite(null)).toBe(false);
    m.bindPendingInvite(B); // no link in this tab: nothing bound
    expect(m.hasPendingInvite(B)).toBe(false);
  });
  it("clearing one user keeps another user's pending invite", async () => {
    localStorage.setItem("brewsip.invite-pending", JSON.stringify({ [A]: 1, [B]: 1 }));
    const m = await load("/");
    m.clearPendingInvite(A);
    expect(m.hasPendingInvite(A)).toBe(false);
    expect(m.hasPendingInvite(B)).toBe(true);
    m.clearPendingInvite(B);
    expect(localStorage.getItem("brewsip.invite-pending")).toBeNull();
  });
  it("keeps a captured invite after the SDK removes the hash until completion", async () => {
    sessionStorage.clear();
    localStorage.clear();
    const m = await load("/#access_token=a&refresh_token=b&type=invite");
    expect(m.captureAuthLink()).toBe("invite");
    window.history.replaceState(null, "", "/?from=email");
    m.bindPendingInvite(A);
    expect(m.captureAuthLink()).toBe("invite");
    expect(m.hasPendingInvite(A)).toBe(true);
  });
  it("completion clears the captured invite and cannot reactivate it without a reload", async () => {
    sessionStorage.clear();
    localStorage.clear();
    const m = await load("/?from=email#access_token=a&refresh_token=b&type=invite");
    expect(m.captureAuthLink()).toBe("invite");
    m.bindPendingInvite(A);
    window.history.replaceState(null, "", "/?from=email");
    m.clearPendingInvite(A);
    expect(m.captureAuthLink()).toBeNull();
    expect(m.hasPendingInvite(A)).toBe(false);
    expect(sessionStorage.getItem("brewsip.invite-link")).toBeNull();
    expect(window.location.search).toBe("?from=email");
  });
  it("clearing the captured link alone does not clear a pending invite", async () => {
    sessionStorage.clear();
    localStorage.clear();
    const m = await load("/#access_token=a&refresh_token=b&type=invite");
    m.captureAuthLink();
    m.bindPendingInvite(A);
    m.clearCapturedAuthLink();
    expect(m.captureAuthLink()).toBeNull();
    expect(m.hasPendingInvite(A)).toBe(true);
  });
  it("a recovery link never creates an invite flag", async () => {
    sessionStorage.clear();
    localStorage.clear();
    const m = await load("/#access_token=a&refresh_token=b&type=recovery");
    expect(m.captureAuthLink()).toBe("recovery");
    m.bindPendingInvite(A);
    expect(m.hasPendingInvite(A)).toBe(false);
  });
  it("a forged link without tokens sets no flag", async () => {
    sessionStorage.clear();
    localStorage.clear();
    const m = await load("/#type=invite");
    expect(m.captureAuthLink()).toBeNull();
    m.bindPendingInvite(A);
    expect(m.hasPendingInvite(A)).toBe(false);
  });
  it("tolerates corrupted storage", async () => {
    localStorage.setItem("brewsip.invite-pending", "not json");
    const m = await load("/");
    expect(m.hasPendingInvite(A)).toBe(false);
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
