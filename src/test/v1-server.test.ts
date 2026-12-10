import { afterEach, describe, expect, it, vi } from "vitest";
const createClient = vi.hoisted(() => vi.fn());
vi.mock("@supabase/supabase-js", () => ({ createClient }));
vi.mock("@tanstack/react-start/server", () => ({
  setResponseHeader: vi.fn(),
  getRequest: () => new Request("http://localhost"),
}));
import { stagingCaller, STAGING_BLOCKER } from "@/lib/v1.server";
afterEach(() => {
  vi.unstubAllEnvs();
  vi.clearAllMocks();
});
describe("V1 server fails closed before network", () => {
  it("missing configuration never creates a database client", async () => {
    vi.stubEnv("BREWSIP_STAGING_URL", "");
    vi.stubEnv("BREWSIP_STAGING_PUBLISHABLE_KEY", "");
    await expect(stagingCaller()).rejects.toThrow(STAGING_BLOCKER);
    expect(createClient).not.toHaveBeenCalled();
  });
  it("Production URL is rejected even with a key", async () => {
    vi.stubEnv("BREWSIP_STAGING_URL", "https://aisvhznkfeyvwtzeekzp.supabase.co");
    vi.stubEnv("BREWSIP_STAGING_PUBLISHABLE_KEY", "sb_publishable_test");
    await expect(stagingCaller()).rejects.toThrow(STAGING_BLOCKER);
    expect(createClient).not.toHaveBeenCalled();
  });
  it("service-role keys cannot be used", async () => {
    vi.stubEnv("BREWSIP_STAGING_URL", "https://tosgmbcoylnkkktkqtwp.supabase.co");
    vi.stubEnv("BREWSIP_STAGING_PUBLISHABLE_KEY", "sb_secret_test");
    await expect(stagingCaller()).rejects.toThrow(STAGING_BLOCKER);
    expect(createClient).not.toHaveBeenCalled();
  });
  it("no bearer identity means no client or reads", async () => {
    vi.stubEnv("BREWSIP_STAGING_URL", "https://tosgmbcoylnkkktkqtwp.supabase.co");
    vi.stubEnv("BREWSIP_STAGING_PUBLISHABLE_KEY", "sb_publishable_test");
    await expect(stagingCaller()).rejects.toThrow("Cần đăng nhập");
    expect(createClient).not.toHaveBeenCalled();
  });
});
describe("Production-issued sessions are refused", () => {
  it("never creates a client for a Production token", async () => {
    vi.stubEnv("BREWSIP_STAGING_URL", "https://tosgmbcoylnkkktkqtwp.supabase.co");
    vi.stubEnv("BREWSIP_STAGING_PUBLISHABLE_KEY", "sb_publishable_test");
    const token = `a.${btoa(JSON.stringify({ iss: "https://aisvhznkfeyvwtzeekzp.supabase.co/auth/v1" }))}.b`;
    vi.doMock("@tanstack/react-start/server", () => ({
      setResponseHeader: vi.fn(),
      getRequest: () =>
        new Request("http://localhost", { headers: { Authorization: `Bearer ${token}` } }),
    }));
    vi.resetModules();
    const mod = await import("@/lib/v1.server");
    await expect(mod.stagingCaller()).rejects.toThrow("không thuộc Staging");
    expect(createClient).not.toHaveBeenCalled();
  });
});
