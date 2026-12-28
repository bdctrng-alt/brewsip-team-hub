import { createClient } from "@supabase/supabase-js";
import { v1Caller } from "./v1.server";
import { contractOf } from "./contract.server";
import { isStagingTarget, PRODUCTION_REF, PRODUCTION_URL, STAGING_URL } from "./access";
import {
  ADMIN_CONTRACT,
  approveFlagAllowed,
  compensationFlagAllowed,
  selfChange,
  type AdminAccount,
  type AdminStore,
  type AuditRow,
  type StoreInput,
  type StoreRoleName,
} from "./admin";

/**
 * Owner-only caller. Layers, none of which replaces another:
 * 1. v1Caller: database chosen from the session issuer (Staging or Production), getUser, active profile.
 * 2. Capability probe (contract 4) only proves the schema exists — not permission.
 * 3. Active Owner check here, and again inside every SECURITY DEFINER RPC in the database.
 */
export async function adminCaller() {
  const ctx = await v1Caller();
  const contract = await contractOf(ctx, "brewsip_admin_contract");
  if (contract.error || contract.data !== ADMIN_CONTRACT)
    throw new Error("Cơ sở dữ liệu chưa có schema Trung tâm quản trị đã nghiệm thu.");
  if (!ctx.access.active || !ctx.access.owner)
    throw new Error("Chỉ Brand Owner đang hoạt động được dùng Trung tâm quản trị.");
  return ctx;
}

/** True when a server key is a secret/service-role key for the Production project. */
export function isProductionServiceKey(key: string | undefined) {
  if (!key) return false;
  if (key.startsWith("sb_secret_")) return true;
  try {
    const part = key.split(".")[1] ?? "";
    const json = JSON.parse(atob(part.replace(/-/g, "+").replace(/_/g, "/"))) as {
      role?: unknown;
      ref?: unknown;
    };
    return json.role === "service_role" && json.ref === PRODUCTION_REF;
  } catch {
    return false;
  }
}

/**
 * Service-role client for the Auth Admin API only (sending invitations); server-only and never
 * used for table writes. It always belongs to the same project as the Owner's session:
 * Staging uses BREWSIP_STAGING_SERVICE_ROLE_KEY, Production uses the server secret
 * SUPABASE_SERVICE_ROLE_KEY that Lovable Cloud provides.
 */
export function authAdmin(target: "staging" | "production") {
  let url: string;
  let key: string | undefined;
  if (target === "staging") {
    key = process.env["BREWSIP_STAGING_SERVICE_ROLE_KEY"];
    const configured = process.env["BREWSIP_STAGING_URL"];
    if (
      !isStagingTarget(configured, process.env["BREWSIP_STAGING_PUBLISHABLE_KEY"]) ||
      configured !== STAGING_URL
    )
      throw new Error("Cấu hình Staging không hợp lệ. Lời mời đã bị chặn.");
    if (!key?.startsWith("sb_secret_"))
      throw new Error("Chưa cấu hình khóa quản trị Staging phía máy chủ. Không gửi lời mời.");
    url = STAGING_URL;
  } else {
    key = process.env["SUPABASE_SERVICE_ROLE_KEY"];
    const configured = process.env["SUPABASE_URL"];
    if (configured && configured.replace(/\/$/, "") !== PRODUCTION_URL)
      throw new Error("Cấu hình máy chủ không khớp Production. Lời mời đã bị chặn.");
    if (!isProductionServiceKey(key))
      throw new Error("Chưa cấu hình khóa quản trị phía máy chủ. Không gửi lời mời.");
    url = PRODUCTION_URL;
  }
  return createClient(url, key!, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { fetch: (i, init) => fetch(i, { ...init, signal: AbortSignal.timeout(10000) }) },
  }).auth.admin;
}

function fail(message: string, error: { code?: string; message?: string } | null): never {
  if (error?.code === "23505")
    throw new Error("Dữ liệu bị trùng (mã cửa hàng hoặc liên kết tài khoản).");
  if (error?.code === "P0001" && error.message) throw new Error(error.message);
  throw new Error(message);
}

export async function readAdmin(input: { q?: string | undefined }) {
  const { supabase } = await adminCaller();
  const [stores, accounts, keepers] = await Promise.all([
    supabase.rpc("brewsip_admin_stores"),
    supabase.rpc("brewsip_admin_accounts", { _q: input.q ?? "" }),
    supabase.rpc("brewsip_admin_stock_keepers"),
  ]);
  if (stores.error) fail("Không tải được danh sách cửa hàng.", stores.error);
  if (accounts.error) fail("Không tải được danh sách tài khoản.", accounts.error);
  if (keepers.error) fail("Không tải được quyền Kho hàng.", keepers.error);
  const stock = (keepers.data ?? []) as { user_id: string; store_id: string }[];
  return {
    stores: (stores.data ?? []) as AdminStore[],
    accounts: ((accounts.data ?? []) as AdminAccount[]).map((a) => ({
      ...a,
      stock_stores: stock.filter((k) => k.user_id === a.user_id).map((k) => k.store_id),
    })),
  };
}

export async function writeStore(input: StoreInput) {
  const { supabase } = await adminCaller();
  const r = await supabase.rpc("brewsip_admin_save_store", {
    _id: input.id ?? null,
    _code: input.store_code,
    _name: input.store_name,
    _address: input.address,
    _active: input.is_active,
    _expected_updated_at: input.expected_updated_at ?? null,
  });
  if (r.error) fail("Không lưu được cửa hàng.", r.error);
  return { id: r.data as string };
}

/**
 * Idempotent invitation:
 * begin (DB locks employee, reuses the open invitation) → Auth invite only when no Auth user
 * is recorded yet, else resend to the same user → record user id → link. Linking failure keeps
 * the invitation as link_failed for retry; no Auth user is ever deleted here.
 */
export async function invite(input: { employee_id: string; email: string; role: StoreRoleName }) {
  const { supabase, target } = await adminCaller();
  const begin = await supabase.rpc("brewsip_admin_begin_invitation", {
    _employee: input.employee_id,
    _email: input.email,
    _role: input.role,
  });
  if (begin.error) fail("Không tạo được lời mời.", begin.error);
  const row = begin.data as { id: string; auth_user_id: string | null; email: string };
  return deliver(supabase, target, row);
}
export async function resend(input: { invitation_id: string }) {
  const { supabase, target } = await adminCaller();
  const r = await supabase.rpc("brewsip_admin_open_invitation", { _id: input.invitation_id });
  if (r.error) fail("Lời mời không còn hiệu lực để gửi lại.", r.error);
  return deliver(
    supabase,
    target,
    r.data as { id: string; auth_user_id: string | null; email: string },
  );
}
type Caller = Awaited<ReturnType<typeof v1Caller>>["supabase"];
async function deliver(
  supabase: Caller,
  target: "staging" | "production",
  row: { id: string; auth_user_id: string | null; email: string },
) {
  const admin = authAdmin(target);
  let userId = row.auth_user_id;
  if (userId) {
    const existing = await admin.getUserById(userId);
    if (existing.error || !existing.data.user) throw new Error("Không đọc được tài khoản đã mời.");
    if (existing.data.user.email_confirmed_at || existing.data.user.last_sign_in_at)
      throw new Error("Tài khoản đã chấp nhận lời mời; không gửi lại.");
  }
  const sent = await admin.inviteUserByEmail(row.email);
  if (sent.error || !sent.data.user) {
    if (sent.error?.code === "email_exists" || sent.error?.status === 422)
      throw new Error(
        "Email đã có tài khoản. Không tạo thêm tài khoản; hãy dùng 'Liên kết tài khoản có sẵn'.",
      );
    throw new Error("Không gửi được email mời. Chưa có thay đổi quyền nào.");
  }
  if (userId && sent.data.user.id !== userId)
    throw new Error("Tài khoản Auth không khớp với lời mời đã ghi. Đã dừng để tránh trùng.");
  userId = sent.data.user.id;
  const record = await supabase.rpc("brewsip_admin_record_invited_user", {
    _id: row.id,
    _user: userId,
  });
  if (record.error)
    fail("Đã gửi email nhưng không ghi nhận được tài khoản. Hãy thử lại.", record.error);
  const linked = await supabase.rpc("brewsip_admin_link_invitation", { _id: row.id });
  if (linked.error) {
    await supabase.rpc("brewsip_admin_mark_link_failed", { _id: row.id });
    return {
      id: row.id,
      linked: false,
      message: "Đã gửi lời mời nhưng chưa liên kết được quyền; bấm Thử lại.",
    };
  }
  return { id: row.id, linked: true, message: "Đã gửi lời mời và liên kết hồ sơ." };
}
/** Cancels only an unaccepted invitation; never deletes or alters an existing Auth account. */
export async function cancelInvitation(input: { invitation_id: string }) {
  const { supabase } = await adminCaller();
  const r = await supabase.rpc("brewsip_admin_cancel_invitation", { _id: input.invitation_id });
  if (r.error) fail("Không hủy được lời mời.", r.error);
  return { ok: true };
}
export async function linkAccount(input: { employee_id: string; user_id: string }) {
  const { supabase } = await adminCaller();
  const r = await supabase.rpc("brewsip_admin_link_account", {
    _employee: input.employee_id,
    _user: input.user_id,
  });
  if (r.error) fail("Không liên kết được tài khoản.", r.error);
  return { ok: true };
}
export async function setAccountStatus(input: {
  user_id: string;
  active: boolean;
  reason: string;
}) {
  const { supabase, access } = await adminCaller();
  if (selfChange(access.userId, input.user_id))
    throw new Error("Không thể tự khóa hoặc mở khóa tài khoản của mình.");
  const r = await supabase.rpc("brewsip_admin_set_active", {
    _user: input.user_id,
    _active: input.active,
    _reason: input.reason,
  });
  if (r.error) fail("Không đổi được trạng thái tài khoản.", r.error);
  return { ok: true };
}
export async function setStoreRole(input: {
  user_id: string;
  store_id: string;
  role: StoreRoleName | null;
  can_view_compensation: boolean;
  can_approve?: boolean;
  reason: string;
}) {
  const { supabase, access } = await adminCaller();
  if (selfChange(access.userId, input.user_id))
    throw new Error("Không thể tự thay đổi quyền của mình.");
  if (!compensationFlagAllowed(input.role, input.can_view_compensation))
    throw new Error("Quyền xem lương chỉ cấp cho Store Manager hoặc Operating Partner.");
  if (!approveFlagAllowed(input.role, input.can_approve ?? false))
    throw new Error("Chỉ Operating Partner được ủy quyền phê duyệt.");
  const r = await supabase.rpc("brewsip_admin_set_store_access", {
    _user: input.user_id,
    _store: input.store_id,
    _role: input.role,
    _can_view_compensation: input.can_view_compensation,
    _can_approve: input.can_approve ?? false,
    _reason: input.reason,
  });
  if (r.error) fail("Không cập nhật được quyền cửa hàng.", r.error);
  return { ok: true };
}
/** Kho hàng of one store and nothing else there. */
export async function setStockKeeper(input: { user_id: string; store_id: string; on: boolean }) {
  const { supabase } = await adminCaller();
  const r = await supabase.rpc("brewsip_admin_set_stock_keeper", {
    _user: input.user_id,
    _store: input.store_id,
    _on: input.on,
  });
  if (r.error) fail("Không đổi được quyền Kho hàng.", r.error);
  return { ok: true };
}
export async function setOwner(input: { user_id: string; grant: boolean; reason: string }) {
  const { supabase, access } = await adminCaller();
  if (selfChange(access.userId, input.user_id))
    throw new Error("Không thể tự cấp hoặc thu hồi Owner.");
  // The database guard (advisory lock + row locks) is the authoritative last-owner protection.
  const r = await supabase.rpc("brewsip_admin_set_owner", {
    _user: input.user_id,
    _grant: input.grant,
    _reason: input.reason,
  });
  if (r.error) fail("Không cập nhật được quyền Owner.", r.error);
  return { ok: true };
}
export async function readAudit(input: {
  q?: string | undefined;
  table?: string | undefined;
  page?: number | undefined;
}) {
  const { supabase } = await adminCaller();
  const page = Math.max(1, Math.min(1000, input.page ?? 1));
  const r = await supabase.rpc("brewsip_admin_audit", {
    _q: input.q ?? "",
    _table: input.table ?? "",
    _offset: (page - 1) * 50,
    _limit: 51,
  });
  if (r.error) fail("Không tải được nhật ký quản trị.", r.error);
  const rows = (r.data ?? []) as AuditRow[];
  return { rows: rows.slice(0, 50), more: rows.length > 50 };
}
/** What one log entry changed: field, before, after (Owner only, SQL 55). */
export async function readAuditChanges(id: string) {
  const { supabase } = await adminCaller();
  const r = await supabase.rpc("brewsip_admin_audit_changes", { _id: id });
  if (r.error) fail("Không tải được chi tiết thay đổi.", r.error);
  return (r.data ?? []) as { field: string; old: string | null; new: string | null }[];
}
export async function readStoreScope(input: { store_id: string }) {
  const { supabase } = await adminCaller();
  const r = await supabase.rpc("brewsip_admin_store_scope", { _store: input.store_id });
  if (r.error) fail("Không tải được phạm vi tài liệu và checklist.", r.error);
  return (r.data ?? []) as {
    kind: "material" | "template";
    id: string;
    title: string;
    owner_store: string;
    applies: boolean;
  }[];
}
export async function writeStoreScope(input: {
  material_id: string;
  store_id: string;
  applies: boolean;
}) {
  const { supabase } = await adminCaller();
  const r = await supabase.rpc("brewsip_admin_set_material_store", {
    _material: input.material_id,
    _store: input.store_id,
    _applies: input.applies,
  });
  if (r.error) fail("Không cập nhật được phạm vi tài liệu.", r.error);
  return { ok: true };
}
/** Display names for people the caller may already see (RLS-scoped RPC); any active role. */
export async function readPeopleNames(ids: string[]) {
  const { supabase } = await v1Caller();
  if (!ids.length) return {} as Record<string, string>;
  const r = await supabase.rpc("brewsip_person_names", { _ids: ids });
  if (r.error) throw new Error("Không tải được tên người thực hiện.");
  return Object.fromEntries(
    ((r.data ?? []) as { user_id: string; full_name: string }[]).map((p) => [
      p.user_id,
      p.full_name,
    ]),
  );
}
