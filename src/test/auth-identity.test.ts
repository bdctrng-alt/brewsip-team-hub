import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
const getUser = vi.hoisted(() => vi.fn());
vi.mock("@/integrations/supabase/client", () => ({
  supabase: { storageKey: "sb-test", auth: { getUser } },
}));
import { forgetVerifiedUser, getKnownUser, getVerifiedUser } from "@/lib/supabase-access";
const save = (user: object | null) =>
  user
    ? localStorage.setItem("sb-test", JSON.stringify({ refresh_token: "r", user }))
    : localStorage.removeItem("sb-test");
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
  const signedIn = (id: string) => save({ id, app_metadata: {} });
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
describe("A slow or missing answer is not a sign-out", () => {
  const user = { id: "u1", app_metadata: {} };
  const failed = (error: object) => getUser.mockResolvedValue({ data: { user: null }, error });
  beforeEach(() => {
    forgetVerifiedUser();
    getUser.mockReset();
    save(user);
  });
  afterEach(() => save(null));
  it("keeps the person in after a timeout, a network error, a busy or failing server", async () => {
    getUser.mockReturnValue(new Promise(() => {}));
    expect(await getVerifiedUser(20)).toEqual(user);
    getUser.mockRejectedValue(new TypeError("Load failed"));
    expect(await getVerifiedUser()).toEqual(user);
    for (const error of [
      { name: "AuthRetryableFetchError", status: 0 },
      { name: "AuthUnknownError" },
      { name: "AuthApiError", status: 429 },
    ]) {
      failed(error);
      expect(await getVerifiedUser()).toEqual(user);
    }
  });
  it("still refuses a revoked or locked login, and a phone without a session", async () => {
    failed({ name: "AuthApiError", status: 403, code: "user_banned" });
    expect(await getVerifiedUser()).toBeNull();
    expect(await getKnownUser()).toBeNull();
    save(null);
    failed({ name: "AuthRetryableFetchError", status: 0 });
    expect(await getVerifiedUser()).toBeNull();
  });
  it("a refusal that arrives late blocks the next page", async () => {
    let answer = (_: unknown) => {};
    getUser.mockReturnValueOnce(new Promise((r) => (answer = r)));
    expect(await getVerifiedUser(20)).toEqual(user);
    failed({ name: "AuthApiError", status: 403 });
    answer({ data: { user: null }, error: { name: "AuthApiError", status: 403 } });
    await new Promise((r) => setTimeout(r));
    expect(await getKnownUser()).toBeNull();
  });
  it("asks again on the next page, without waiting", async () => {
    failed({ name: "AuthRetryableFetchError", status: 0 });
    await getKnownUser();
    getUser.mockReturnValue(new Promise(() => {}));
    expect(await getKnownUser()).toEqual(user);
    await vi.waitFor(() => expect(getUser).toHaveBeenCalledTimes(2));
  });
});
