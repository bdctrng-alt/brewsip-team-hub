import { createClient } from "@supabase/supabase-js";
import { getRequest, setResponseHeader } from "@tanstack/react-start/server";
import { contractOf } from "./contract.server";
import {
  tokenIssuedByStaging,
  tokenSubject,
  can,
  hasOperationalAccess,
  resolveTarget,
  type Access,
  type EmployeeInput,
} from "./access";

export const STAGING_BLOCKER =
  "Phiên Staging bị chặn: máy chủ chưa cấu hình Staging. Không có thao tác nào được gửi đi.";
/** Supabase did not answer: says nothing about the account, so the app may keep going and ask again. */
export class NoAnswerError extends Error {}
const SLOW = "Mạng đang yếu hoặc máy chủ trả lời chậm. Bạn vẫn đang đăng nhập, bấm Kiểm tra lại.";
/**
 * Verified caller for V1 business screens. The database is chosen from the session issuer
 * (resolveTarget): a Staging session only reaches Staging, a Production session only reaches
 * Production. The chosen project verifies the token (getUser) and RLS does the rest.
 */
export async function v1Caller() {
  setResponseHeader("Cache-Control", "no-store");
  const authorization = getRequest().headers.get("Authorization") ?? "";
  if (!authorization.startsWith("Bearer "))
    throw new Error("Cần đăng nhập bằng tài khoản đã được cấp quyền.");
  const token = authorization.slice(7);
  const target = resolveTarget(token, {
    url: process.env["BREWSIP_STAGING_URL"],
    key: process.env["BREWSIP_STAGING_PUBLISHABLE_KEY"],
  });
  if (!target) {
    if (tokenIssuedByStaging(token)) throw new Error(STAGING_BLOCKER);
    throw new Error("Phiên đăng nhập không thuộc hệ thống Brewsip. Truy cập đã bị chặn.");
  }
  const { url, key } = target;
  const supabase = createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: {
      headers: { Authorization: authorization },
      fetch: (input, init) => fetch(input, { ...init, signal: AbortSignal.timeout(8000) }),
    },
  });
  // The token names the person; everything is asked at once and nothing is returned until the auth
  // server has confirmed that same person. The database also checks the token on every query.
  const id = tokenSubject(token);
  if (!id) throw new Error("Phiên đăng nhập không hợp lệ hoặc đã hết hạn.");
  const [user, contract, profile, roles, memberships, stores] = await Promise.all([
    supabase.auth.getUser(token),
    contractOf({ supabase, target: target.name }, "brewsip_v1_contract"),
    supabase.from("profiles").select("is_active").eq("id", id).maybeSingle(),
    supabase.from("user_roles").select("role").eq("user_id", id),
    supabase
      .from("user_store_access")
      .select("store_id,role,can_view_compensation,can_approve")
      .eq("user_id", id),
    supabase.from("stores").select("id,store_name,is_active").eq("is_active", true),
  ]);
  if (
    user.error &&
    (user.error.name === "AuthRetryableFetchError" ||
      user.error.status === 429 ||
      (user.error.status ?? 0) >= 500)
  )
    throw new NoAnswerError(SLOW);
  if (user.error || user.data.user?.id !== id)
    throw new Error("Phiên đăng nhập không hợp lệ hoặc đã hết hạn.");
  if (contract.error || contract.data !== 1)
    throw new Error("Ứng dụng đang được cập nhật. Thử lại sau ít phút hoặc báo Owner.");
  if ([profile, roles, memberships, stores].some((r) => r.error))
    throw new NoAnswerError("Không tải được quyền truy cập. Bấm Kiểm tra lại.");
  const access: Access = {
    userId: id,
    active: profile.data?.is_active === true,
    owner: roles.data?.some((r) => r.role === "owner") ?? false,
    storeRoles: memberships.data ?? [],
    stores: stores.data ?? [],
  };
  if (!hasOperationalAccess(access))
    throw new Error("Tài khoản bị khóa hoặc chưa được cấp quyền vận hành.");
  return { supabase, access, target: target.name };
}
/** What the app shell needs: the rights, plus the stores where the person only does the stock. */
export async function readAccess(): Promise<Access> {
  const { supabase, access } = await v1Caller();
  if (access.owner) return access;
  const r = await supabase.rpc("brewsip_my_stock_stores");
  // An extra on top of the rights: trouble here never keeps anybody out of the app.
  return { ...access, stockStores: r.error ? [] : (r.data ?? []) };
}
const employeeColumns =
  "id,employee_code,full_name,phone,position,employment_type,store_id,user_id,start_date,date_of_birth,status,created_at,updated_at";
export async function readEmployees(input: {
  store?: string | undefined;
  q?: string | undefined;
  status?: string | undefined;
  type?: string | undefined;
  page?: number | undefined;
}) {
  const { supabase, access } = await v1Caller();
  const page = Math.max(1, Math.min(10000, input.page ?? 1));
  let query = supabase
    .from("employees")
    .select(employeeColumns, { count: "exact" })
    .order("employee_code")
    .range((page - 1) * 25, page * 25 - 1);
  if (input.store) query = query.eq("store_id", input.store);
  if (!access.owner) {
    const ids = access.stores.filter((s) => can(access, "employees.read", s.id)).map((s) => s.id);
    if (ids.length) query = query.or(`store_id.in.(${ids.join(",")}),user_id.eq.${access.userId}`);
    else query = query.eq("user_id", access.userId);
  }
  // Name, staff code or phone; characters with a meaning in the filter syntax are dropped.
  const words = (input.q ?? "").replace(/[%_*,()"'\\:.]/g, "").trim();
  if (words)
    query = query.or(
      ["full_name", "employee_code", "phone"].map((c) => `${c}.ilike."%${words}%"`).join(","),
    );
  if (input.status) query = query.eq("status", input.status);
  if (input.type) query = query.eq("employment_type", input.type);
  const { data, count, error } = await query;
  if (error) throw new Error("Không tải được danh sách nhân sự.");
  return { employees: data ?? [], count: count ?? 0, access };
}
export async function writeEmployee(input: EmployeeInput) {
  const { supabase, access } = await v1Caller();
  if (!can(access, "employees.manage", input.store_id))
    throw new Error("Bạn không có quyền quản lý nhân sự tại cửa hàng này.");
  if (input.id) {
    const current = await supabase.from("employees").select("store_id").eq("id", input.id).single();
    if (current.error || !can(access, "employees.manage", current.data.store_id))
      throw new Error("Không có quyền sửa hồ sơ này.");
    if (current.data.store_id !== input.store_id && !access.owner)
      throw new Error("Chỉ Owner được chuyển nhân viên sang cửa hàng khác.");
  }
  // Staff codes are generated by the database and locked; never send one.
  const { id, employee_code: _code, ...fields } = input;
  const payload = {
    ...fields,
    ...(id ? {} : { employee_code: "" }),
    start_date: fields.start_date || null,
    date_of_birth: fields.date_of_birth || null,
    // New profiles always start as "Đang làm"; status changes happen when editing.
    ...(id ? {} : { status: "active" as const }),
  };
  const result = id
    ? await supabase.from("employees").update(payload).eq("id", id).select("id").single()
    : await supabase.from("employees").insert(payload).select("id").single();
  if (result.error)
    throw new Error(
      result.error.code === "23505"
        ? "Mã nhân viên đã tồn tại."
        : result.error.code === "23514" && /date_of_birth/.test(result.error.message ?? "")
          ? "Ngày sinh không hợp lệ: năm sinh phải từ 1940 đến 2015."
          : result.error.code === "23514"
            ? "Có thông tin không hợp lệ. Kiểm tra lại ngày tháng và số điện thoại."
            : result.error.code === "42501"
              ? /cấp thấp hơn/.test(result.error.message ?? "")
                ? "Chỉ sửa được hồ sơ của người có cấp thấp hơn bạn."
                : "Bạn không có quyền lưu hồ sơ ở cửa hàng này."
              : "Không lưu được hồ sơ. Kiểm tra quyền và dữ liệu.",
    );
  return { id: result.data.id as string };
}

/** The caller's own pay (rule 2: everyone sees their own salary). RLS limits rows to what they may see. */
export async function readMyPay() {
  const { supabase, access } = await v1Caller();
  const me = await supabase
    .from("employees")
    .select("id,full_name,store_id")
    .eq("user_id", access.userId);
  if (me.error) throw new Error("Không tải được hồ sơ của bạn.");
  const ids = (me.data ?? []).map((e) => e.id as string);
  if (!ids.length) return [];
  const pay = await supabase
    .from("employee_compensation")
    .select("employee_id,base_salary,hourly_rate,updated_at")
    .in("employee_id", ids);
  if (pay.error) throw new Error("Không tải được lương của bạn.");
  return (pay.data ?? []).map((p) => ({
    employee_id: p.employee_id as string,
    store_id: (me.data ?? []).find((e) => e.id === p.employee_id)?.store_id as string,
    base_salary: p.base_salary === null ? null : Number(p.base_salary),
    hourly_rate: p.hourly_rate === null ? null : Number(p.hourly_rate),
    updated_at: p.updated_at as string,
  }));
}
export async function readDashboard(store?: string) {
  const { supabase, access } = await v1Caller();
  const employee = supabase
    .from("employees")
    .select("id", { count: "exact", head: true })
    .eq("status", "active");
  const runs = supabase.from("checklist_shift_runs").select("id", { count: "exact", head: true });
  const pending = supabase
    .from("violation_records")
    .select("id", { count: "exact", head: true })
    .eq("status", "pending");
  const materials = supabase
    .from("training_materials")
    .select("id", { count: "exact", head: true })
    .eq("status", "published");
  const results = await Promise.all(
    [employee, runs, pending, materials].map((q) => (store ? q.eq("store_id", store) : q)),
  );
  if (results.some((r) => r.error)) throw new Error("Không tải được số liệu vận hành.");
  const activity = access.owner
    ? await supabase
        .from("audit_logs")
        .select("id,action,table_name,created_at")
        .order("created_at", { ascending: false })
        .limit(15)
    : null;
  if (activity?.error) throw new Error("Không tải được lịch sử hoạt động.");
  return {
    employees: results[0]?.count ?? 0,
    runs: results[1]?.count ?? 0,
    pending: results[2]?.count ?? 0,
    materials: results[3]?.count ?? 0,
    activity: activity?.data ?? [],
    owner: access.owner,
  };
}
