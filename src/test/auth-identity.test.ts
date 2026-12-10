import { beforeEach, describe, expect, it, vi } from "vitest";
const getUser = vi.hoisted(() => vi.fn());
vi.mock("@/integrations/supabase/client", () => ({ supabase: { auth: { getUser } } }));
import { getVerifiedUser } from "@/lib/supabase-access";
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
