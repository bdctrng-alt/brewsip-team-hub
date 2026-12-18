import { v1Caller } from "./v1.server";
import type { LoginStatus, TempPassword } from "./phone-login";
import type { StoreRoleName } from "./admin";

/**
 * Phone logins and password resets (SQL 21). Caller-scoped RPCs only: the database checks that the
 * caller is Quản lý trở lên at the employee's store and ranks above the employee (Owner: anyone
 * but themselves), writes the account, and logs who did it. No service-role key is used.
 */
function fail(message: string, error: { code?: string; message?: string } | null): never {
  if (error?.code === "P0001" && error.message) throw new Error(error.message);
  if (error?.code === "PGRST202" || error?.code === "42883")
    throw new Error("Cơ sở dữ liệu chưa có chức năng đăng nhập bằng số điện thoại.");
  throw new Error(message);
}

export async function readLoginStatus(ids: string[]) {
  const { supabase } = await v1Caller();
  if (!ids.length) return [] as LoginStatus[];
  const r = await supabase.rpc("brewsip_login_status", { _employees: ids });
  if (r.error) fail("Không tải được thông tin tài khoản đăng nhập.", r.error);
  return (r.data ?? []) as LoginStatus[];
}

export async function createPhoneLogin(input: { employee_id: string; role: StoreRoleName }) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_create_phone_login", {
    _employee: input.employee_id,
    _role: input.role,
  });
  if (r.error) fail("Không tạo được tài khoản.", r.error);
  const d = r.data as TempPassword;
  return { login: d.login, temp_password: d.temp_password } satisfies TempPassword;
}

export async function resetLoginPassword(input: { employee_id: string }) {
  const { supabase } = await v1Caller();
  const r = await supabase.rpc("brewsip_reset_login_password", { _employee: input.employee_id });
  if (r.error) fail("Không đặt lại được mật khẩu.", r.error);
  return r.data as TempPassword;
}
