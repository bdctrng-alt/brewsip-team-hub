import { useState } from "react";
import { useServerFn } from "@tanstack/react-start";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { createPhoneLogin, getLoginStatus, resetLoginPassword } from "@/lib/phone-login.functions";
import type { TempPassword } from "@/lib/phone-login";
import type { StoreRoleName } from "@/lib/admin";
import { ROLES } from "@/lib/nav";
import { useAuth } from "./AuthProvider";
import { Button } from "./ui/button";
import { Label } from "./ui/label";

const RANK: Record<string, number> = {
  owner: 60,
  operating_partner: 50,
  partner: 40,
  manager: 30,
  shift_leader: 20,
  staff: 10,
};
const STORE_ROLES: StoreRoleName[] = [
  "operating_partner",
  "partner",
  "manager",
  "shift_leader",
  "staff",
];
const roleLabel = (r: string) => ROLES.find((x) => x.key === r)?.label ?? r;

/**
 * Login of one employee (SQL 21). Quản lý trở lên create a phone + password login, or set a new
 * temporary password when someone forgets theirs. The database decides who may do it (rank above
 * the employee at that store; Owner on anyone but themself) and logs every action.
 */
export function LoginSection({ employeeId, storeId }: { employeeId: string; storeId: string }) {
  const { access } = useAuth();
  const queryClient = useQueryClient();
  const load = useServerFn(getLoginStatus);
  const create = useServerFn(createPhoneLogin);
  const reset = useServerFn(resetLoginPassword);
  const key = ["v1-login-status", access?.userId, employeeId];
  const q = useQuery({
    queryKey: key,
    queryFn: () => load({ data: { ids: [employeeId] } }),
    enabled: !!access,
    retry: false,
  });
  const myRank = access?.owner
    ? 60
    : Math.max(
        0,
        ...(access?.storeRoles ?? [])
          .filter((r) => r.store_id === storeId)
          .map((r) => RANK[r.role] ?? 0),
      );
  const roles = STORE_ROLES.filter((r) => access?.owner || RANK[r]! < myRank);
  const [role, setRole] = useState<StoreRoleName>("staff");
  const [confirmReset, setConfirmReset] = useState(false);
  const [issued, setIssued] = useState<(TempPassword & { kind: "new" | "reset" }) | null>(null);
  const done = (kind: "new" | "reset") => (r: TempPassword) => {
    setIssued({ ...r, kind });
    setConfirmReset(false);
    void queryClient.invalidateQueries({ queryKey: ["v1-login-status"] });
    void queryClient.invalidateQueries({ queryKey: ["v1-employees"] });
  };
  const createM = useMutation({
    mutationFn: () => create({ data: { employee_id: employeeId, role } }),
    onSuccess: done("new"),
  });
  const resetM = useMutation({
    mutationFn: () => reset({ data: { employee_id: employeeId } }),
    onSuccess: done("reset"),
  });

  if (q.isPending || q.error) return null;
  const s = q.data?.[0];
  // Shown only to people who may manage this login (the person themself sees nothing here).
  if (!s?.can_manage) return null;
  const error = createM.error?.message || resetM.error?.message;

  return (
    <section aria-label="Tài khoản đăng nhập" className="space-y-2 rounded-lg border p-3">
      <h2 className="font-semibold">Tài khoản đăng nhập</h2>
      {issued ? (
        <div role="status" className="space-y-2 rounded-lg bg-accent p-3 text-sm">
          <p className="font-medium">
            {issued.kind === "new" ? "Đã tạo tài khoản." : "Đã đặt lại mật khẩu."} Đưa cho nhân
            viên:
          </p>
          <p>
            Đăng nhập bằng: <strong className="text-base">{issued.login}</strong>
          </p>
          <p>
            Mật khẩu tạm:{" "}
            <strong className="font-mono text-lg tracking-wider">{issued.temp_password}</strong>
          </p>
          <p className="text-xs text-muted-foreground">
            Mật khẩu này chỉ hiện một lần. Lần đăng nhập đầu, app sẽ yêu cầu nhân viên đổi sang mật
            khẩu của mình.
          </p>
          <div className="flex flex-wrap gap-2">
            <Button
              size="sm"
              variant="outline"
              onClick={() =>
                void navigator.clipboard?.writeText(
                  `Đăng nhập Brewsip\nSố điện thoại: ${issued.login}\nMật khẩu tạm: ${issued.temp_password}`,
                )
              }
            >
              Sao chép để gửi Zalo
            </Button>
            <Button size="sm" variant="ghost" onClick={() => setIssued(null)}>
              Xong
            </Button>
          </div>
        </div>
      ) : s.has_login ? (
        <div className="space-y-2 text-sm">
          <p>
            Đăng nhập bằng: <strong>{s.login}</strong>
            {s.login_kind === "phone" ? " (số điện thoại)" : " (email)"}
          </p>
          {s.must_change && (
            <p className="text-muted-foreground">Nhân viên chưa đổi mật khẩu tạm.</p>
          )}
          {confirmReset ? (
            <div className="space-y-2 rounded-lg bg-muted p-3">
              <p>
                Tạo mật khẩu tạm mới cho nhân viên này? Mật khẩu cũ sẽ không dùng được nữa và nhân
                viên bị đăng xuất khỏi mọi máy.
              </p>
              <div className="flex gap-2">
                <Button size="sm" disabled={resetM.isPending} onClick={() => resetM.mutate()}>
                  {resetM.isPending ? "Đang đặt lại…" : "Đồng ý đặt lại"}
                </Button>
                <Button size="sm" variant="ghost" onClick={() => setConfirmReset(false)}>
                  Thôi
                </Button>
              </div>
            </div>
          ) : (
            <Button size="sm" variant="outline" onClick={() => setConfirmReset(true)}>
              Đặt lại mật khẩu
            </Button>
          )}
        </div>
      ) : !s.phone_ok ? (
        <p className="text-sm text-muted-foreground">
          Chưa có tài khoản. Số điện thoại trong hồ sơ chưa đúng 10 số (ví dụ 0912345678); sửa hồ sơ
          trước rồi tạo tài khoản.
        </p>
      ) : (
        <div className="space-y-2 text-sm">
          <p className="text-muted-foreground">
            Chưa có tài khoản. Tạo tài khoản để nhân viên đăng nhập bằng số điện thoại trong hồ sơ,
            không cần email.
          </p>
          <div className="space-y-1">
            <Label htmlFor="login-role">Vai trò</Label>
            <select
              id="login-role"
              className="h-9 w-full rounded-md border bg-background px-2"
              value={role}
              onChange={(e) => setRole(e.target.value as StoreRoleName)}
            >
              {roles.map((r) => (
                <option key={r} value={r}>
                  {roleLabel(r)}
                </option>
              ))}
            </select>
          </div>
          <Button size="sm" disabled={createM.isPending} onClick={() => createM.mutate()}>
            {createM.isPending ? "Đang tạo…" : "Tạo tài khoản bằng số điện thoại"}
          </Button>
        </div>
      )}
      {error && (
        <p role="alert" className="text-sm text-destructive">
          {error}
        </p>
      )}
    </section>
  );
}
