import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
const h = vi.hoisted(() => ({
  rpc: vi.fn(),
  access: { userId: "owner", active: true, owner: true, storeRoles: [], stores: [] },
  target: "staging" as "staging" | "production",
  admin: { getUserById: vi.fn(), inviteUserByEmail: vi.fn(), deleteUser: vi.fn() },
}));
vi.mock("@/lib/v1.server", () => ({
  v1Caller: async () => ({ supabase: { rpc: h.rpc }, access: h.access, target: h.target }),
}));
vi.mock("@supabase/supabase-js", () => ({ createClient: () => ({ auth: { admin: h.admin } }) }));
import {
  adminCaller,
  cancelInvitation,
  invite,
  resend,
  setOwner,
  setStoreRole,
} from "@/lib/admin.server";

const ok = (data: unknown) => ({ data, error: null });
function rpcs(map: Record<string, unknown>) {
  h.rpc.mockImplementation(async (name: string) => (name in map ? map[name] : ok(null)));
}
beforeEach(() => {
  vi.stubEnv("BREWSIP_STAGING_URL", "https://tosgmbcoylnkkktkqtwp.supabase.co");
  vi.stubEnv("BREWSIP_STAGING_PUBLISHABLE_KEY", "sb_publishable_x");
  vi.stubEnv("BREWSIP_STAGING_SERVICE_ROLE_KEY", "sb_secret_x");
  h.access = { userId: "owner", active: true, owner: true, storeRoles: [], stores: [] };
  h.target = "staging";
});
afterEach(() => {
  vi.unstubAllEnvs();
  vi.clearAllMocks();
});
const called = (name: string) => h.rpc.mock.calls.some((c) => c[0] === name);

describe("admin caller", () => {
  it("contract 4 alone never grants access", async () => {
    rpcs({ brewsip_admin_contract: ok(4) });
    h.access = { ...h.access, owner: false };
    await expect(adminCaller()).rejects.toThrow("Chỉ Brand Owner");
  });
  it("wrong contract blocks", async () => {
    rpcs({ brewsip_admin_contract: ok(3) });
    await expect(adminCaller()).rejects.toThrow("chưa có schema");
  });
  it("auth admin refuses a Production URL", async () => {
    vi.stubEnv("BREWSIP_STAGING_URL", "https://aisvhznkfeyvwtzeekzp.supabase.co");
    rpcs({
      brewsip_admin_contract: ok(4),
      brewsip_admin_begin_invitation: ok({ id: "i", auth_user_id: null, email: "a@b.vn" }),
    });
    await expect(invite({ employee_id: "e", email: "a@b.vn", role: "staff" })).rejects.toThrow(
      "không hợp lệ",
    );
    expect(h.admin.inviteUserByEmail).not.toHaveBeenCalled();
  });
});
describe("Production invitations", () => {
  const begin = {
    brewsip_admin_contract: { data: 4, error: null },
    brewsip_admin_begin_invitation: {
      data: { id: "i", auth_user_id: null, email: "a@b.vn" },
      error: null,
    },
  };
  it("refuse without the server service key", async () => {
    h.target = "production";
    vi.stubEnv("SUPABASE_SERVICE_ROLE_KEY", "");
    rpcs(begin);
    await expect(invite({ employee_id: "e", email: "a@b.vn", role: "staff" })).rejects.toThrow(
      "Chưa cấu hình khóa quản trị",
    );
    expect(h.admin.inviteUserByEmail).not.toHaveBeenCalled();
  });
  it("refuse when the server is wired to another project", async () => {
    h.target = "production";
    vi.stubEnv("SUPABASE_URL", "https://tosgmbcoylnkkktkqtwp.supabase.co");
    vi.stubEnv("SUPABASE_SERVICE_ROLE_KEY", "sb_secret_x");
    rpcs(begin);
    await expect(invite({ employee_id: "e", email: "a@b.vn", role: "staff" })).rejects.toThrow(
      "không khớp Production",
    );
    expect(h.admin.inviteUserByEmail).not.toHaveBeenCalled();
  });
  it("never uses the Staging key for a Production Owner", async () => {
    h.target = "production";
    vi.stubEnv("SUPABASE_SERVICE_ROLE_KEY", "");
    rpcs(begin);
    await expect(invite({ employee_id: "e", email: "a@b.vn", role: "staff" })).rejects.toThrow();
    expect(h.admin.inviteUserByEmail).not.toHaveBeenCalled();
  });
});
describe("idempotent invitations", () => {
  it("existing email is never duplicated or linked", async () => {
    rpcs({
      brewsip_admin_contract: ok(4),
      brewsip_admin_begin_invitation: ok({ id: "i", auth_user_id: null, email: "a@b.vn" }),
    });
    h.admin.inviteUserByEmail.mockResolvedValue({
      data: { user: null },
      error: { code: "email_exists", status: 422 },
    });
    await expect(invite({ employee_id: "e", email: "a@b.vn", role: "staff" })).rejects.toThrow(
      "Liên kết tài khoản có sẵn",
    );
    expect(called("brewsip_admin_record_invited_user")).toBe(false);
    expect(called("brewsip_admin_link_invitation")).toBe(false);
  });
  it("resend reuses the recorded user and refuses a different one", async () => {
    rpcs({
      brewsip_admin_contract: ok(4),
      brewsip_admin_open_invitation: ok({ id: "i", auth_user_id: "u1", email: "a@b.vn" }),
    });
    h.admin.getUserById.mockResolvedValue({ data: { user: { id: "u1" } }, error: null });
    h.admin.inviteUserByEmail.mockResolvedValue({ data: { user: { id: "u2" } }, error: null });
    await expect(resend({ invitation_id: "i" })).rejects.toThrow("không khớp");
    expect(called("brewsip_admin_record_invited_user")).toBe(false);
  });
  it("accepted account is not re-invited", async () => {
    rpcs({
      brewsip_admin_contract: ok(4),
      brewsip_admin_open_invitation: ok({ id: "i", auth_user_id: "u1", email: "a@b.vn" }),
    });
    h.admin.getUserById.mockResolvedValue({
      data: { user: { id: "u1", email_confirmed_at: "2026-01-01" } },
      error: null,
    });
    await expect(resend({ invitation_id: "i" })).rejects.toThrow("đã chấp nhận");
    expect(h.admin.inviteUserByEmail).not.toHaveBeenCalled();
  });
  it("link failure after invite is recorded for retry, never deletes the user", async () => {
    rpcs({
      brewsip_admin_contract: ok(4),
      brewsip_admin_begin_invitation: ok({ id: "i", auth_user_id: null, email: "a@b.vn" }),
      brewsip_admin_link_invitation: { data: null, error: { code: "P0001", message: "x" } },
    });
    h.admin.inviteUserByEmail.mockResolvedValue({ data: { user: { id: "u1" } }, error: null });
    const r = await invite({ employee_id: "e", email: "a@b.vn", role: "staff" });
    expect(r.linked).toBe(false);
    expect(called("brewsip_admin_mark_link_failed")).toBe(true);
    expect(h.admin.deleteUser).not.toHaveBeenCalled();
  });
  it("cancel never touches the Auth admin API", async () => {
    rpcs({ brewsip_admin_contract: ok(4) });
    await cancelInvitation({ invitation_id: "i" });
    expect(h.admin.deleteUser).not.toHaveBeenCalled();
    expect(h.admin.inviteUserByEmail).not.toHaveBeenCalled();
  });
});
describe("role changes", () => {
  it("no self grant", async () => {
    rpcs({ brewsip_admin_contract: ok(4) });
    await expect(setOwner({ user_id: "owner", grant: false, reason: "test" })).rejects.toThrow(
      "tự cấp",
    );
  });
  it("last-owner refusal from the database is surfaced", async () => {
    rpcs({
      brewsip_admin_contract: ok(4),
      brewsip_admin_set_owner: {
        data: null,
        error: { code: "P0001", message: "Không thể thu hồi Owner cuối cùng." },
      },
    });
    await expect(setOwner({ user_id: "u2", grant: false, reason: "test" })).rejects.toThrow(
      "Owner cuối cùng",
    );
  });
  it("compensation flag for non-manager never reaches the database", async () => {
    rpcs({ brewsip_admin_contract: ok(4) });
    await expect(
      setStoreRole({
        user_id: "u2",
        store_id: "s",
        role: "staff",
        can_view_compensation: true,
        reason: "test",
      }),
    ).rejects.toThrow("Store Manager");
    expect(called("brewsip_admin_set_store_role")).toBe(false);
  });
});
