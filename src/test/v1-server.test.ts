import { afterEach, describe, expect, it, vi } from "vitest";
const createClient = vi.hoisted(() => vi.fn());
const header = vi.hoisted(() => ({ value: "" }));
vi.mock("@supabase/supabase-js", () => ({ createClient }));
vi.mock("@tanstack/react-start/server", () => ({
  setResponseHeader: vi.fn(),
  getRequest: () =>
    new Request("http://localhost", {
      headers: header.value ? { Authorization: header.value } : {},
    }),
}));
import { NoAnswerError, v1Caller, STAGING_BLOCKER } from "@/lib/v1.server";
const STAGING = "https://tosgmbcoylnkkktkqtwp.supabase.co";
const PRODUCTION = "https://aisvhznkfeyvwtzeekzp.supabase.co";
const token = (iss: string) => `a.${btoa(JSON.stringify({ iss }))}.b`;
afterEach(() => {
  vi.unstubAllEnvs();
  vi.clearAllMocks();
  header.value = "";
});
describe("V1 server fails closed before network", () => {
  it("no bearer identity means no client or reads", async () => {
    await expect(v1Caller()).rejects.toThrow("Cần đăng nhập");
    expect(createClient).not.toHaveBeenCalled();
  });
  it("a token from an unknown project is refused", async () => {
    header.value = `Bearer ${token("https://evil.supabase.co/auth/v1")}`;
    await expect(v1Caller()).rejects.toThrow("không thuộc hệ thống Brewsip");
    expect(createClient).not.toHaveBeenCalled();
  });
  it("a Staging token without Staging config is refused", async () => {
    vi.stubEnv("BREWSIP_STAGING_URL", "");
    vi.stubEnv("BREWSIP_STAGING_PUBLISHABLE_KEY", "");
    header.value = `Bearer ${token(`${STAGING}/auth/v1`)}`;
    await expect(v1Caller()).rejects.toThrow(STAGING_BLOCKER);
    expect(createClient).not.toHaveBeenCalled();
  });
  it("a Staging token is never sent to Production when config points there", async () => {
    vi.stubEnv("BREWSIP_STAGING_URL", PRODUCTION);
    vi.stubEnv("BREWSIP_STAGING_PUBLISHABLE_KEY", "sb_publishable_test");
    header.value = `Bearer ${token(`${STAGING}/auth/v1`)}`;
    await expect(v1Caller()).rejects.toThrow(STAGING_BLOCKER);
    expect(createClient).not.toHaveBeenCalled();
  });
  it("service-role keys cannot be used as the Staging key", async () => {
    vi.stubEnv("BREWSIP_STAGING_URL", STAGING);
    vi.stubEnv("BREWSIP_STAGING_PUBLISHABLE_KEY", "sb_secret_test");
    header.value = `Bearer ${token(`${STAGING}/auth/v1`)}`;
    await expect(v1Caller()).rejects.toThrow(STAGING_BLOCKER);
    expect(createClient).not.toHaveBeenCalled();
  });
});
describe("sessions go only to the project that issued them", () => {
  const failingClient = {
    auth: { getUser: async () => ({ data: { user: null }, error: { message: "bad" } }) },
  };
  it("Production session uses the Production project and publishable key", async () => {
    createClient.mockReturnValue(failingClient);
    header.value = `Bearer ${token(`${PRODUCTION}/auth/v1`)}`;
    await expect(v1Caller()).rejects.toThrow("không hợp lệ");
    expect(createClient).toHaveBeenCalledTimes(1);
    expect(createClient.mock.calls[0]?.[0]).toBe(PRODUCTION);
    expect(String(createClient.mock.calls[0]?.[1])).toMatch(/^sb_publishable_/);
  });
  it("Staging session uses the configured Staging project", async () => {
    vi.stubEnv("BREWSIP_STAGING_URL", STAGING);
    vi.stubEnv("BREWSIP_STAGING_PUBLISHABLE_KEY", "sb_publishable_test");
    createClient.mockReturnValue(failingClient);
    header.value = `Bearer ${token(`${STAGING}/auth/v1`)}`;
    await expect(v1Caller()).rejects.toThrow("không hợp lệ");
    expect(createClient.mock.calls[0]?.[0]).toBe(STAGING);
    expect(createClient.mock.calls[0]?.[1]).toBe("sb_publishable_test");
  });
  it("tells a busy auth server from a refused session", async () => {
    const answer = (error: object) =>
      createClient.mockReturnValue({
        auth: { getUser: async () => ({ data: { user: null }, error }) },
        rpc: async () => ({ data: 1, error: null }),
        from: () => {
          const q = { select: () => q, eq: () => q, maybeSingle: () => q, data: null, error: null };
          return q;
        },
      });
    header.value = `Bearer a.${btoa(JSON.stringify({ iss: `${PRODUCTION}/auth/v1`, sub: "0fae87ce-6433-41eb-8e7a-cf18c2bc5bcc" }))}.b`;
    answer({ name: "AuthRetryableFetchError", status: 0 });
    await expect(v1Caller()).rejects.toBeInstanceOf(NoAnswerError);
    answer({ name: "AuthApiError", status: 403 });
    const refused = await v1Caller().catch((e: unknown) => e);
    expect(refused).not.toBeInstanceOf(NoAnswerError);
    expect(String(refused)).toContain("không hợp lệ");
  });
});
