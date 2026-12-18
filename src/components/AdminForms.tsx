import { displayLogin } from "@/lib/phone-login";
import { useState, type FormEvent, type ReactNode } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import {
  cancelInvitation,
  getStoreScope,
  inviteAccount,
  linkExistingAccount,
  resendInvitation,
  saveStore,
  setAccountActive,
  setMaterialStore,
  setOwnerRole,
  setStoreRole,
} from "@/lib/admin.functions";
import {
  ACCOUNT_STATE_LABEL,
  ROLE_LABEL,
  accountState,
  canCancel,
  canResend,
  storeInput,
  type AdminAccount,
  type AdminStore,
  type StoreRoleName,
} from "@/lib/admin";
import { OperationError } from "./OperationalUI";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { Label } from "./ui/label";
import { Badge } from "./ui/badge";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";

export function useAdminWrite<T, R>(action: (data: T) => Promise<R>, onSaved?: (r: R) => void) {
  const client = useQueryClient();
  const [error, setError] = useState("");
  const mutation = useMutation({
    mutationFn: async (data: T) => {
      try {
        return { ok: true as const, result: await action(data) };
      } catch (e) {
        return {
          ok: false as const,
          error: e instanceof Error ? e.message : "Không lưu được thay đổi.",
        };
      }
    },
    onSuccess: async (r) => {
      if (!r.ok) return setError(r.error);
      setError("");
      await Promise.all(
        ["v1-admin", "v1-admin-audit", "v1-admin-scope", "v1-training"].map((key) =>
          client.invalidateQueries({ queryKey: [key] }),
        ),
      );
      onSaved?.(r.result);
    },
  });
  return { ...mutation, error };
}

function Modal({
  title,
  desc,
  onClose,
  children,
}: {
  title: string;
  desc: string;
  onClose: () => void;
  children: ReactNode;
}) {
  return (
    <Dialog open onOpenChange={(o) => !o && onClose()}>
      <DialogContent className="max-h-[90vh] overflow-y-auto">
        <DialogTitle>{title}</DialogTitle>
        <DialogDescription>{desc}</DialogDescription>
        {children}
      </DialogContent>
    </Dialog>
  );
}
const select = "h-9 w-full rounded-md border bg-background px-3 text-sm";
export const STORE_ROLES: StoreRoleName[] = [
  "operating_partner",
  "partner",
  "manager",
  "shift_leader",
  "staff",
];

export function StoreForm({ store, onClose }: { store: AdminStore | null; onClose: () => void }) {
  const save = useServerFn(saveStore);
  const [form, setForm] = useState({
    store_code: store?.store_code ?? "",
    store_name: store?.store_name ?? "",
    address: store?.address ?? "",
    is_active: store?.is_active ?? true,
  });
  const [invalid, setInvalid] = useState("");
  const write = useAdminWrite(
    (data: Parameters<typeof save>[0]["data"]) => save({ data }),
    onClose,
  );
  const submit = (e: FormEvent) => {
    e.preventDefault();
    const parsed = storeInput.safeParse({
      ...form,
      ...(store ? { id: store.id, expected_updated_at: store.updated_at } : {}),
    });
    if (!parsed.success)
      return setInvalid(parsed.error.issues[0]?.message ?? "Dữ liệu không hợp lệ.");
    setInvalid("");
    write.mutate(parsed.data);
  };
  return (
    <Modal
      title={store ? "Sửa cửa hàng" : "Thêm cửa hàng"}
      desc="Mã cửa hàng là duy nhất. Cửa hàng không bị xóa; dùng ngừng hoạt động để giữ lịch sử."
      onClose={onClose}
    >
      <form onSubmit={submit} className="space-y-3">
        <div className="space-y-1">
          <Label htmlFor="store-code">Mã cửa hàng</Label>
          <Input
            id="store-code"
            value={form.store_code}
            onChange={(e) => setForm({ ...form, store_code: e.target.value })}
          />
        </div>
        <div className="space-y-1">
          <Label htmlFor="store-name">Tên cửa hàng</Label>
          <Input
            id="store-name"
            value={form.store_name}
            onChange={(e) => setForm({ ...form, store_name: e.target.value })}
          />
        </div>
        <div className="space-y-1">
          <Label htmlFor="store-address">Địa chỉ</Label>
          <Input
            id="store-address"
            value={form.address}
            onChange={(e) => setForm({ ...form, address: e.target.value })}
          />
        </div>
        <label className="flex items-center gap-2 text-sm">
          <input
            type="checkbox"
            checked={form.is_active}
            onChange={(e) => setForm({ ...form, is_active: e.target.checked })}
          />
          Đang hoạt động (cửa hàng ngừng hoạt động không nhận phân công mới, lịch sử vẫn xem được)
        </label>
        <OperationError error={invalid || write.error} />
        <Button type="submit" disabled={write.isPending}>
          {write.isPending ? "Đang lưu..." : "Lưu cửa hàng"}
        </Button>
      </form>
    </Modal>
  );
}

export function StoreScope({ store, onClose }: { store: AdminStore; onClose: () => void }) {
  const fetchScope = useServerFn(getStoreScope);
  const toggle = useServerFn(setMaterialStore);
  const scope = useQuery({
    queryKey: ["v1-admin-scope", store.id],
    queryFn: () => fetchScope({ data: { store_id: store.id } }),
    retry: false,
  });
  const write = useAdminWrite((data: { material_id: string; store_id: string; applies: boolean }) =>
    toggle({ data }),
  );
  return (
    <Modal
      title={`Phạm vi áp dụng — ${store.store_name}`}
      desc="Tài liệu đào tạo có thể áp dụng cho nhiều cửa hàng. Checklist chung theo ca giữ nguyên theo cửa hàng sở hữu."
      onClose={onClose}
    >
      <OperationError error={scope.error instanceof Error ? scope.error.message : write.error} />
      {scope.isPending ? (
        <p className="text-sm">Đang tải...</p>
      ) : (
        <ul className="space-y-2">
          {(scope.data ?? []).map((item) => (
            <li
              key={`${item.kind}-${item.id}`}
              className="flex items-center justify-between gap-3 rounded-lg border px-3 py-2 text-sm"
            >
              <span className="min-w-0 truncate">
                {item.kind === "material" ? "Tài liệu" : "Checklist"}: {item.title}
              </span>
              {item.kind === "material" && item.owner_store !== store.id ? (
                <label className="flex shrink-0 items-center gap-2">
                  <input
                    type="checkbox"
                    checked={item.applies}
                    disabled={write.isPending || !store.is_active}
                    aria-label={`Áp dụng ${item.title}`}
                    onChange={(e) =>
                      write.mutate({
                        material_id: item.id,
                        store_id: store.id,
                        applies: e.target.checked,
                      })
                    }
                  />
                  Áp dụng
                </label>
              ) : (
                <span className="shrink-0 text-xs text-muted-foreground">Thuộc cửa hàng này</span>
              )}
            </li>
          ))}
          {scope.data?.length === 0 && (
            <li className="text-sm text-muted-foreground">Chưa có tài liệu hoặc checklist.</li>
          )}
        </ul>
      )}
    </Modal>
  );
}

export function InviteForm({
  account,
  stores,
  onClose,
}: {
  account: AdminAccount;
  stores: AdminStore[];
  onClose: () => void;
}) {
  const send = useServerFn(inviteAccount);
  const [email, setEmail] = useState(account.email ?? "");
  const [role, setRole] = useState<StoreRoleName>("staff");
  const [notice, setNotice] = useState("");
  const store = stores.find((s) => s.id === account.employee_store_id);
  const write = useAdminWrite(
    (data: { employee_id: string; email: string; role: StoreRoleName }) => send({ data }),
    (r) => setNotice(r.message),
  );
  return (
    <Modal
      title={`Mời ${account.full_name}`}
      desc="Gửi lời mời đặt mật khẩu qua email. Gửi lại không tạo thêm tài khoản."
      onClose={onClose}
    >
      <form
        className="space-y-3"
        onSubmit={(e) => {
          e.preventDefault();
          if (account.employee_id) write.mutate({ employee_id: account.employee_id, email, role });
        }}
      >
        <div className="space-y-1">
          <Label htmlFor="invite-email">Email</Label>
          <Input
            id="invite-email"
            type="email"
            required
            value={email}
            onChange={(e) => setEmail(e.target.value)}
          />
        </div>
        <div className="space-y-1">
          <Label htmlFor="invite-role">
            Vai trò tại {store?.store_name ?? "cửa hàng của hồ sơ"}
          </Label>
          <select
            id="invite-role"
            className={select}
            value={role}
            onChange={(e) => setRole(e.target.value as StoreRoleName)}
          >
            {STORE_ROLES.map((r) => (
              <option key={r} value={r}>
                {ROLE_LABEL[r]}
              </option>
            ))}
          </select>
        </div>
        {store && !store.is_active && (
          <OperationError error="Cửa hàng đã ngừng hoạt động; không thể mời mới." />
        )}
        <OperationError error={write.error} />
        {notice && (
          <p role="status" className="text-sm text-primary">
            {notice}
          </p>
        )}
        <Button type="submit" disabled={write.isPending || !store?.is_active}>
          {write.isPending ? "Đang gửi..." : "Gửi lời mời"}
        </Button>
      </form>
    </Modal>
  );
}

export function LinkForm({
  account,
  accounts,
  onClose,
}: {
  account: AdminAccount;
  accounts: AdminAccount[];
  onClose: () => void;
}) {
  const link = useServerFn(linkExistingAccount);
  const candidates = accounts.filter((a) => a.user_id && !a.employee_id);
  const [user, setUser] = useState(candidates[0]?.user_id ?? "");
  const write = useAdminWrite(
    (data: { employee_id: string; user_id: string }) => link({ data }),
    onClose,
  );
  return (
    <Modal
      title={`Liên kết tài khoản có sẵn — ${account.full_name}`}
      desc="Mỗi tài khoản chỉ liên kết với một hồ sơ nhân viên."
      onClose={onClose}
    >
      {candidates.length === 0 ? (
        <p className="text-sm text-muted-foreground">
          Không có tài khoản nào đang chưa liên kết hồ sơ.
        </p>
      ) : (
        <form
          className="space-y-3"
          onSubmit={(e) => {
            e.preventDefault();
            if (account.employee_id && user)
              write.mutate({ employee_id: account.employee_id, user_id: user });
          }}
        >
          <Label htmlFor="link-user">Tài khoản</Label>
          <select
            id="link-user"
            className={select}
            value={user}
            onChange={(e) => setUser(e.target.value)}
          >
            {candidates.map((c) => (
              <option key={c.user_id} value={c.user_id ?? ""}>
                {c.full_name}
                {c.email ? ` · ${displayLogin(c.email)}` : ""}
              </option>
            ))}
          </select>
          <OperationError error={write.error} />
          <Button type="submit" disabled={write.isPending}>
            Liên kết
          </Button>
        </form>
      )}
    </Modal>
  );
}

function ReasonAction({
  label,
  confirm,
  onConfirm,
  pending,
  variant = "outline",
}: {
  label: string;
  confirm: string;
  onConfirm: (reason: string) => void;
  pending: boolean;
  variant?: "outline" | "destructive";
}) {
  const [open, setOpen] = useState(false);
  const [reason, setReason] = useState("");
  return (
    <>
      <Button size="sm" variant={variant} disabled={pending} onClick={() => setOpen(true)}>
        {label}
      </Button>
      {open && (
        <Modal title={label} desc={confirm} onClose={() => setOpen(false)}>
          <form
            className="space-y-3"
            onSubmit={(e) => {
              e.preventDefault();
              onConfirm(reason);
              setOpen(false);
              setReason("");
            }}
          >
            <Label htmlFor="reason">Lý do (ghi vào nhật ký)</Label>
            <Input
              id="reason"
              required
              minLength={3}
              value={reason}
              onChange={(e) => setReason(e.target.value)}
            />
            <Button type="submit" variant={variant}>
              Xác nhận
            </Button>
          </form>
        </Modal>
      )}
    </>
  );
}

export function AccountDetail({
  account,
  stores,
  accounts,
  selfId,
  onClose,
}: {
  account: AdminAccount;
  stores: AdminStore[];
  accounts: AdminAccount[];
  selfId: string;
  onClose: () => void;
}) {
  const resend = useServerFn(resendInvitation);
  const cancel = useServerFn(cancelInvitation);
  const status = useServerFn(setAccountActive);
  const owner = useServerFn(setOwnerRole);
  const role = useServerFn(setStoreRole);
  const [mode, setMode] = useState<"" | "invite" | "link">("");
  const [notice, setNotice] = useState("");
  const resendW = useAdminWrite(
    (data: { invitation_id: string }) => resend({ data }),
    (r) => setNotice(r.message),
  );
  const cancelW = useAdminWrite(
    (data: { invitation_id: string }) => cancel({ data }),
    () => setNotice("Đã hủy lời mời. Tài khoản đã tồn tại không bị xóa."),
  );
  const statusW = useAdminWrite((data: { user_id: string; active: boolean; reason: string }) =>
    status({ data }),
  );
  const ownerW = useAdminWrite((data: { user_id: string; grant: boolean; reason: string }) =>
    owner({ data }),
  );
  const roleW = useAdminWrite((data: Parameters<typeof role>[0]["data"]) => role({ data }));
  const [draft, setDraft] = useState({
    store_id: stores.find((s) => s.is_active)?.id ?? "",
    role: "staff" as StoreRoleName,
    comp: false,
    approve: false,
  });
  const state = accountState(account);
  const self = account.user_id === selfId;
  const storeName = (id: string) => stores.find((s) => s.id === id)?.store_name ?? "Cửa hàng";
  const error = resendW.error || cancelW.error || statusW.error || ownerW.error || roleW.error;
  return (
    <Modal
      title={account.full_name}
      desc={displayLogin(account.email) || "Chưa có tài khoản đăng nhập"}
      onClose={onClose}
    >
      <div className="space-y-4 text-sm">
        <div className="flex flex-wrap gap-2">
          <Badge variant="secondary">{ACCOUNT_STATE_LABEL[state]}</Badge>
          {account.owner && <Badge>Brand Owner</Badge>}
          {self && <Badge variant="outline">Tài khoản của bạn</Badge>}
        </div>
        <OperationError error={error} />
        {notice && (
          <p role="status" className="text-primary">
            {notice}
          </p>
        )}

        {account.employee_id &&
          !account.user_id &&
          !account.invitation?.status?.match(/pending|sent|link_failed/) && (
            <div className="flex flex-wrap gap-2">
              <Button size="sm" onClick={() => setMode("invite")}>
                Mời qua email
              </Button>
              <Button size="sm" variant="outline" onClick={() => setMode("link")}>
                Liên kết tài khoản có sẵn
              </Button>
            </div>
          )}
        {account.invitation && canResend(account.invitation.status) && (
          <div className="flex flex-wrap gap-2">
            <Button
              size="sm"
              variant="outline"
              disabled={resendW.isPending}
              onClick={() => resendW.mutate({ invitation_id: account.invitation!.id })}
            >
              {account.invitation.status === "link_failed"
                ? "Thử lại liên kết / gửi lại"
                : "Gửi lại lời mời"}
            </Button>
            {canCancel(account.invitation.status) && (
              <Button
                size="sm"
                variant="destructive"
                disabled={cancelW.isPending}
                onClick={() => cancelW.mutate({ invitation_id: account.invitation!.id })}
              >
                Hủy lời mời
              </Button>
            )}
          </div>
        )}

        {account.user_id && !self && (
          <section className="space-y-3">
            <div className="flex flex-wrap gap-2">
              <ReasonAction
                label={account.is_active === false ? "Kích hoạt lại" : "Khóa tài khoản"}
                confirm="Tài khoản bị khóa mất mọi quyền đọc/ghi dữ liệu ngay cả khi phiên còn hiệu lực."
                variant={account.is_active === false ? "outline" : "destructive"}
                pending={statusW.isPending}
                onConfirm={(reason) =>
                  statusW.mutate({
                    user_id: account.user_id!,
                    active: account.is_active === false,
                    reason,
                  })
                }
              />
              <ReasonAction
                label={account.owner ? "Thu hồi Owner" : "Cấp Owner"}
                confirm="Owner là quyền toàn chuỗi. Không thể thu hồi Owner đang hoạt động cuối cùng."
                pending={ownerW.isPending}
                onConfirm={(reason) =>
                  ownerW.mutate({ user_id: account.user_id!, grant: !account.owner, reason })
                }
              />
            </div>
            <h4 className="font-medium">Quyền theo cửa hàng</h4>
            <ul className="space-y-2">
              {account.roles.map((r) => (
                <li
                  key={r.store_id}
                  className="flex items-center justify-between gap-2 rounded-lg border px-3 py-2"
                >
                  <span>
                    {storeName(r.store_id)} · {ROLE_LABEL[r.role]}
                    {r.can_view_compensation ||
                    r.role === "operating_partner" ||
                    r.role === "partner"
                      ? " · Xem lương"
                      : ""}
                    {r.can_approve ? " · Được ủy quyền phê duyệt" : ""}
                  </span>
                  <ReasonAction
                    label="Thu hồi"
                    confirm={`Thu hồi quyền tại ${storeName(r.store_id)}.`}
                    pending={roleW.isPending}
                    onConfirm={(reason) =>
                      roleW.mutate({
                        user_id: account.user_id!,
                        store_id: r.store_id,
                        role: null,
                        can_view_compensation: false,
                        reason,
                      })
                    }
                  />
                </li>
              ))}
              {account.roles.length === 0 && (
                <li className="text-muted-foreground">Chưa có quyền cửa hàng.</li>
              )}
            </ul>
            <div className="grid gap-2 rounded-lg border p-3 sm:grid-cols-2">
              <select
                aria-label="Cửa hàng"
                className={select}
                value={draft.store_id}
                onChange={(e) => setDraft({ ...draft, store_id: e.target.value })}
              >
                {stores
                  .filter((s) => s.is_active)
                  .map((s) => (
                    <option key={s.id} value={s.id}>
                      {s.store_name}
                    </option>
                  ))}
              </select>
              <select
                aria-label="Vai trò"
                className={select}
                value={draft.role}
                onChange={(e) =>
                  setDraft({
                    ...draft,
                    role: e.target.value as StoreRoleName,
                    comp: false,
                    approve: false,
                  })
                }
              >
                {STORE_ROLES.map((r) => (
                  <option key={r} value={r}>
                    {ROLE_LABEL[r]}
                  </option>
                ))}
              </select>
              {/* Operating Partner and Partner always see salaries of their stores (Owner 2026-12-11). */}
              {draft.role === "manager" && (
                <label className="flex items-center gap-2 sm:col-span-2">
                  <input
                    type="checkbox"
                    checked={draft.comp}
                    onChange={(e) => setDraft({ ...draft, comp: e.target.checked })}
                  />
                  Cho phép xem lương nhân viên cửa hàng này
                </label>
              )}
              {draft.role === "operating_partner" && (
                <label className="flex items-start gap-2 sm:col-span-2">
                  <input
                    type="checkbox"
                    className="mt-1"
                    checked={draft.approve}
                    onChange={(e) => setDraft({ ...draft, approve: e.target.checked })}
                  />
                  <span>
                    Ủy quyền phê duyệt
                    <span className="block text-xs text-muted-foreground">
                      Được duyệt tài liệu đào tạo, biên bản vi phạm, chỉ tiêu KPI và bảng chia
                      thưởng của cửa hàng này. Tăng lương do Owner hoặc Partner duyệt. Không ai được
                      tự duyệt đề xuất của chính mình.
                    </span>
                  </span>
                </label>
              )}
              <div className="sm:col-span-2">
                <ReasonAction
                  label="Gán / đổi quyền"
                  confirm="Gán vai trò tại cửa hàng đang hoạt động. Thay đổi được ghi nhật ký."
                  pending={roleW.isPending || !draft.store_id}
                  onConfirm={(reason) =>
                    roleW.mutate({
                      user_id: account.user_id!,
                      store_id: draft.store_id,
                      role: draft.role,
                      can_view_compensation: draft.comp,
                      can_approve: draft.approve,
                      reason,
                    })
                  }
                />
              </div>
            </div>
          </section>
        )}
        {self && (
          <p className="text-muted-foreground">
            Bạn không thể tự thay đổi quyền hoặc trạng thái của chính mình.
          </p>
        )}
      </div>
      {mode === "invite" && (
        <InviteForm account={account} stores={stores} onClose={() => setMode("")} />
      )}
      {mode === "link" && (
        <LinkForm account={account} accounts={accounts} onClose={() => setMode("")} />
      )}
    </Modal>
  );
}
