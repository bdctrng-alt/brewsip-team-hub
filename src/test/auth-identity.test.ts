import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
const getUser = vi.hoisted(() => vi.fn());
const getSession = vi.hoisted(() => vi.fn());
vi.mock("@/integrations/supabase/client", () => ({ supabase: { auth: { getUser, getSession } } }));
import { forgetVerifiedUser, getKnownUser, getVerifiedUser } from "@/lib/supabase-access";
describe("Verified authentication identity", () => {
  beforeEach(() => {
    getUser.mockReset();
  });
  it("rejects a missing session", async () => {
    getUser.mockResolvedValue({ data: { user: null }, error: null });
    expect(await getVerifiedUser()).toBeNull();
    expect(getUser).toHaveBeenCalledOnce();
  });
  it("rejects an invalid session even if a user object exists", async () => {
    getUser.mockResolvedValue({
      data: { user: { id: "not-verified" } },
      error: { message: "invalid" },
    });
    expect(await getVerifiedUser()).toBeNull();
  });
  it("keeps a verified role-less user unchanged, without granting an Owner role", async () => {
    const user = {
      id: "verified-user",
      email: "staff@example.test",
      app_metadata: {},
      user_metadata: {},
    };
    getUser.mockResolvedValue({ data: { user }, error: null });
    expect(await getVerifiedUser()).toEqual(user);
    expect(user.app_metadata).toEqual({});
    expect(user.user_metadata).toEqual({});
    expect(getUser).toHaveBeenCalledOnce();
  });
});
describe("Moving between pages (getKnownUser)", () => {
  const user = { id: "u1", app_metadata: {} };
  const signedIn = (id: string) =>
    getSession.mockResolvedValue({ data: { session: { user: { id } } } });
  beforeEach(() => {
    vi.useFakeTimers({ toFake: ["Date"] });
    forgetVerifiedUser();
    getUser.mockReset().mockResolvedValue({ data: { user }, error: null });
    signedIn("u1");
  });
  afterEach(() => {
    vi.useRealTimers();
  });
  it("asks the auth server first, then answers from memory", async () => {
    expect(await getKnownUser()).toEqual(user);
    expect(await getKnownUser()).toEqual(user);
    expect(getUser).toHaveBeenCalledOnce();
  });
  it("checks again after signing out, for another account, and after 10 minutes", async () => {
    await getKnownUser();
    forgetVerifiedUser();
    await getKnownUser();
    expect(getUser).toHaveBeenCalledTimes(2);
    signedIn("u2");
    await getKnownUser();
    expect(getUser).toHaveBeenCalledTimes(3);
    signedIn("u1");
    vi.setSystemTime(Date.now() + 11 * 60_000);
    await getKnownUser();
    expect(getUser).toHaveBeenCalledTimes(4);
  });
  it("does not wait for the background check, but a refused one blocks the next page", async () => {
    await getKnownUser();
    vi.setSystemTime(Date.now() + 60_000);
    getUser.mockResolvedValue({ data: { user: null }, error: { message: "revoked" } });
    expect(await getKnownUser()).toEqual(user);
    await getVerifiedUser();
    expect(await getKnownUser()).toBeNull();
  });
  it("never remembers a temporary password mark, nor an answer from before a sign-out", async () => {
    getUser.mockResolvedValue({
      data: { user: { id: "u1", app_metadata: { must_change_password: true } } },
      error: null,
    });
    await getKnownUser();
    getUser.mockResolvedValue({ data: { user }, error: null });
    expect(await getKnownUser()).toEqual(user);
    forgetVerifiedUser();
    const late = getVerifiedUser();
    forgetVerifiedUser();
    await late;
    getUser.mockResolvedValue({ data: { user: null }, error: null });
    expect(await getKnownUser()).toBeNull();
  });
});
