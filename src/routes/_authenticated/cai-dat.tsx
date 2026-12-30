import { ACTIONS, TABLES, auditField, auditValue } from "@/lib/activity-labels";
import { displayLogin } from "@/lib/phone-login";
import { createFileRoute } from "@tanstack/react-router";
import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { PageHeader } from "@/components/AppShell";
import { Tabs, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { useAuth } from "@/components/AuthProvider";
import { getAdmin, getAdminAudit, getAuditChanges } from "@/lib/admin.functions";
import {
  ACCOUNT_STATE_LABEL,
  ROLE_LABEL,
  accountState,
  type AdminAccount,
  type AdminStore,
} from "@/lib/admin";
import { AccountDetail, StoreForm, StoreScope, STORE_ROLES } from "@/components/AdminForms";
import { OperationError } from "@/components/OperationalUI";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Badge } from "@/components/ui/badge";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";

import { KioskSettings } from "@/components/AttendanceAdmin";
export const Route = createFileRoute("/_authenticated/cai-dat")({
  validateSearch: z.object({
    tab: z.string().optional(),
    q: z.string().optional(),
    store: z.string().optional(),
    role: z.string().optional(),
    state: z.string().optional(),
    table: z.string().optional(),
    page: z.number().optional(),
  }),
  head: () => ({
    meta: [
      { title: "Cài đặt — Brewsip Staff" },
      {
        name: "description",
        content: "Trung tâm quản trị cửa hàng, tài khoản và phân quyền Brewsip Staff",
      },
      { property: "og:title", content: "Cài đặt — Brewsip Staff" },
      {
        property: "og:description",
        content: "Trung tâm quản trị cửa hàng, tài khoản và phân quyền Brewsip Staff",
      },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: Settings,
});

const TABS = [
  { key: "stores", label: "Cửa hàng" },
  { key: "accounts", label: "Tài khoản" },
  { key: "roles", label: "Mỗi vai trò được làm gì" },
  { key: "kiosk", label: "Máy chấm công" },
  { key: "audit", label: "Lịch sử thay đổi" },
] as const;
const select = "h-10 min-w-0 rounded-md border bg-background px-3 text-sm";

function Settings() {
  const { access } = useAuth();
  const search = Route.useSearch();
  const navigate = Route.useNavigate();
  const tab = TABS.some((t) => t.key === search.tab) ? search.tab! : "stores";
  const fetchAdmin = useServerFn(getAdmin);
  const owner = !!access?.owner && !!access.active;
  const admin = useQuery({
    queryKey: ["v1-admin"],
    queryFn: () => fetchAdmin({ data: {} }),
    enabled: owner,
    retry: false,
  });
  const set = (patch: Record<string, string | number | undefined>) =>
    navigate({ to: ".", search: (prev) => ({ ...prev, ...patch }) });

  if (!owner)
    return (
      <>
        <PageHeader title="Cài đặt" desc="Cửa hàng, tài khoản và quyền của từng người" />
        <p role="alert" className="rounded-lg border p-4 text-sm text-muted-foreground">
          Chỉ Owner mới vào được trang này.
        </p>
      </>
    );
  const stores = admin.data?.stores ?? [];
  const accounts = admin.data?.accounts ?? [];
  return (
    <>
      <PageHeader title="Cài đặt" desc="Cửa hàng, tài khoản và quyền của từng người" />
      <Tabs value={tab} onValueChange={(k) => set({ tab: k, page: undefined })}>
        <TabsList className="mb-4">
          {TABS.map((t) => (
            <TabsTrigger key={t.key} value={t.key}>
              {t.label}
            </TabsTrigger>
          ))}
        </TabsList>
      </Tabs>
      <OperationError error={admin.error instanceof Error ? admin.error.message : ""} />
      {admin.isPending && <p className="text-sm text-muted-foreground">Đang tải…</p>}
      {admin.data && tab === "stores" && (
        <StoresTab stores={stores} q={search.q ?? ""} state={search.state ?? ""} set={set} />
      )}
      {admin.data && (tab === "accounts" || tab === "roles") && (
        <AccountsTab
          mode={tab}
          accounts={accounts}
          stores={stores}
          selfId={access!.userId}
          q={search.q ?? ""}
          store={search.store ?? ""}
          role={search.role ?? ""}
          state={search.state ?? ""}
          set={set}
        />
      )}
      {admin.data && tab === "kiosk" && <KioskSettings stores={stores} />}
      {tab === "audit" && (
        <AuditTab
          q={search.q ?? ""}
          table={search.table ?? ""}
          page={Math.max(1, Math.floor(search.page ?? 1))}
          set={set}
        />
      )}
    </>
  );
}

type Setter = (patch: Record<string, string | number | undefined>) => void;

function StoresTab({
  stores,
  q,
  state,
  set,
}: {
  stores: AdminStore[];
  q: string;
  state: string;
  set: Setter;
}) {
  const [edit, setEdit] = useState<AdminStore | null | "new">(null);
  const [scope, setScope] = useState<AdminStore | null>(null);
  const rows = stores.filter(
    (s) =>
      (!q || `${s.store_code} ${s.store_name}`.toLowerCase().includes(q.toLowerCase())) &&
      (!state || (state === "active" ? s.is_active : !s.is_active)),
  );
  return (
    <section className="space-y-3">
      <div className="grid grid-cols-2 gap-2 sm:flex sm:flex-wrap">
        <Input
          aria-label="Tìm cửa hàng"
          placeholder="Tìm mã hoặc tên"
          className="col-span-2 sm:max-w-xs"
          defaultValue={q}
          onChange={(e) => set({ q: e.target.value || undefined })}
        />
        <select
          aria-label="Trạng thái cửa hàng"
          className={select}
          value={state}
          onChange={(e) => set({ state: e.target.value || undefined })}
        >
          <option value="">Mọi trạng thái</option>
          <option value="active">Đang hoạt động</option>
          <option value="inactive">Ngừng hoạt động</option>
        </select>
        <Button onClick={() => setEdit("new")}>Thêm cửa hàng</Button>
      </div>
      <div className="rounded-xl border bg-card">
        <Table className="stack-table">
          <TableHeader>
            <TableRow>
              <TableHead>Mã</TableHead>
              <TableHead>Tên</TableHead>
              <TableHead>Nhân viên</TableHead>
              <TableHead>Quản lý</TableHead>
              <TableHead>Partner</TableHead>
              <TableHead>Trạng thái</TableHead>
              <TableHead />
            </TableRow>
          </TableHeader>
          <TableBody>
            {rows.map((s) => (
              <TableRow key={s.id}>
                <TableCell data-label="Mã" className="font-medium">
                  {s.store_code}
                </TableCell>
                <TableCell className="stack-title font-medium">{s.store_name}</TableCell>
                <TableCell data-label="Nhân viên">{s.employee_count}</TableCell>
                <TableCell data-label="Quản lý">{s.managers.join(", ") || "—"}</TableCell>
                <TableCell data-label="Partner">{s.partners.join(", ") || "—"}</TableCell>
                <TableCell data-label="Trạng thái">
                  <Badge variant={s.is_active ? "secondary" : "outline"}>
                    {s.is_active ? "Đang hoạt động" : "Ngừng hoạt động"}
                  </Badge>
                </TableCell>
                <TableCell className="space-x-2 whitespace-nowrap">
                  <Button size="sm" variant="outline" onClick={() => setEdit(s)}>
                    Sửa
                  </Button>
                  <Button size="sm" variant="ghost" onClick={() => setScope(s)}>
                    Tài liệu dùng chung
                  </Button>
                </TableCell>
              </TableRow>
            ))}
            {rows.length === 0 && (
              <TableRow>
                <TableCell colSpan={7} className="text-muted-foreground">
                  Không có cửa hàng phù hợp.
                </TableCell>
              </TableRow>
            )}
          </TableBody>
        </Table>
      </div>
      {edit && <StoreForm store={edit === "new" ? null : edit} onClose={() => setEdit(null)} />}
      {scope && <StoreScope store={scope} onClose={() => setScope(null)} />}
    </section>
  );
}

function AccountsTab({
  mode,
  accounts,
  stores,
  selfId,
  q,
  store,
  role,
  state,
  set,
}: {
  mode: "accounts" | "roles";
  accounts: AdminAccount[];
  stores: AdminStore[];
  selfId: string;
  q: string;
  store: string;
  role: string;
  state: string;
  set: Setter;
}) {
  const [open, setOpen] = useState<string | null>(null);
  const key = (a: AdminAccount) => a.employee_id ?? a.user_id ?? a.full_name;
  const rows = accounts.filter((a) => {
    const text = `${a.full_name} ${a.email ?? ""}`.toLowerCase();
    return (
      (!q || text.includes(q.toLowerCase())) &&
      (!store || a.employee_store_id === store || a.roles.some((r) => r.store_id === store)) &&
      (!role || (role === "owner" ? a.owner : a.roles.some((r) => r.role === role))) &&
      (!state || accountState(a) === state)
    );
  });
  const current = accounts.find((a) => key(a) === open);
  const storeName = (id: string | null) => stores.find((s) => s.id === id)?.store_name ?? "—";
  return (
    <section className="space-y-3">
      <div className="grid grid-cols-2 gap-2 sm:flex sm:flex-wrap">
        <Input
          aria-label="Tìm tài khoản"
          placeholder="Tìm tên hoặc email"
          className="col-span-2 sm:max-w-xs"
          defaultValue={q}
          onChange={(e) => set({ q: e.target.value || undefined })}
        />
        <select
          aria-label="Lọc cửa hàng"
          className={select}
          value={store}
          onChange={(e) => set({ store: e.target.value || undefined })}
        >
          <option value="">Mọi cửa hàng</option>
          {stores.map((s) => (
            <option key={s.id} value={s.id}>
              {s.store_name}
            </option>
          ))}
        </select>
        <select
          aria-label="Lọc vai trò"
          className={select}
          value={role}
          onChange={(e) => set({ role: e.target.value || undefined })}
        >
          <option value="">Mọi vai trò</option>
          <option value="owner">{ROLE_LABEL.owner}</option>
          {STORE_ROLES.map((r) => (
            <option key={r} value={r}>
              {ROLE_LABEL[r]}
            </option>
          ))}
        </select>
        <select
          aria-label="Lọc trạng thái"
          className={select}
          value={state}
          onChange={(e) => set({ state: e.target.value || undefined })}
        >
          <option value="">Mọi trạng thái</option>
          {Object.entries(ACCOUNT_STATE_LABEL).map(([k, v]) => (
            <option key={k} value={k}>
              {v}
            </option>
          ))}
        </select>
      </div>
      <p className="text-sm text-muted-foreground">
        Muốn thêm người mới: tạo hồ sơ ở trang Nhân sự trước, rồi quay lại đây để mời họ đăng nhập.
      </p>
      <div className="rounded-xl border bg-card">
        <Table className={`stack-table ${mode === "accounts" ? "stack-fold" : ""}`}>
          <TableHeader>
            <TableRow>
              <TableHead>Nhân viên</TableHead>
              <TableHead>Đăng nhập bằng</TableHead>
              {mode === "accounts" ? (
                <>
                  <TableHead>Cửa hàng</TableHead>
                  <TableHead>Trạng thái</TableHead>
                </>
              ) : (
                <TableHead>Vai trò</TableHead>
              )}
              <TableHead />
            </TableRow>
          </TableHeader>
          <TableBody>
            {rows.map((a) => (
              <TableRow key={key(a)}>
                <TableCell className="stack-title font-medium">
                  {a.full_name}
                  {mode === "accounts" && (
                    <span className="block text-sm font-normal text-muted-foreground md:hidden">
                      <span className="block break-all">{displayLogin(a.email)}</span>
                      {[
                        a.employee_store_id && storeName(a.employee_store_id),
                        ACCOUNT_STATE_LABEL[accountState(a)],
                      ]
                        .filter(Boolean)
                        .join(" · ")}
                    </span>
                  )}
                </TableCell>
                <TableCell data-label="Đăng nhập bằng">{displayLogin(a.email) || "—"}</TableCell>
                {mode === "accounts" ? (
                  <>
                    <TableCell data-label="Cửa hàng">{storeName(a.employee_store_id)}</TableCell>
                    <TableCell data-label="Trạng thái">
                      <Badge variant="secondary">{ACCOUNT_STATE_LABEL[accountState(a)]}</Badge>
                    </TableCell>
                  </>
                ) : (
                  <TableCell className="text-sm">
                    {[
                      a.owner ? "Owner (tất cả cửa hàng)" : "",
                      ...a.roles.map(
                        (r) =>
                          `${ROLE_LABEL[r.role]} tại ${storeName(r.store_id)}${r.can_view_compensation ? " (xem lương)" : ""}${r.can_approve ? " (được duyệt thay Owner)" : ""}`,
                      ),
                      ...(a.stock_stores ?? []).map((id) => `Chỉ Kho hàng tại ${storeName(id)}`),
                    ]
                      .filter(Boolean)
                      .join(" · ") || "Chưa có quyền"}
                  </TableCell>
                )}
                <TableCell>
                  <Button size="sm" variant="outline" onClick={() => setOpen(key(a))}>
                    Chi tiết
                  </Button>
                </TableCell>
              </TableRow>
            ))}
            {rows.length === 0 && (
              <TableRow>
                <TableCell colSpan={5} className="stack-title text-muted-foreground">
                  Không có tài khoản phù hợp.
                </TableCell>
              </TableRow>
            )}
          </TableBody>
        </Table>
      </div>
      {current && (
        <AccountDetail
          account={current}
          stores={stores}
          accounts={accounts}
          selfId={selfId}
          onClose={() => setOpen(null)}
        />
      )}
    </section>
  );
}

const AUDIT_TABLES = [
  "",
  "stores",
  "profiles",
  "user_roles",
  "user_store_access",
  "employees",
  "account_invitations",
  "training_material_stores",
];
/** "Xem chi tiết": the fields one entry changed, before and after. Loaded only when opened. */
function AuditChanges({ id }: { id: string }) {
  const [open, setOpen] = useState(false);
  const load = useServerFn(getAuditChanges);
  const q = useQuery({
    queryKey: ["v1-admin-audit", "changes", id],
    queryFn: () => load({ data: { id } }),
    enabled: open,
    retry: false,
  });
  if (!open)
    return (
      <button
        type="button"
        className="block min-h-9 text-sm text-primary underline underline-offset-2"
        onClick={() => setOpen(true)}
      >
        Xem chi tiết
      </button>
    );
  return (
    <div className="mt-1 text-xs">
      {q.isLoading && "Đang tải…"}
      {q.error && <span role="alert">{q.error.message}</span>}
      {q.data?.length === 0 && "Không có trường nào đổi."}
      <ul className="space-y-0.5">
        {q.data?.map((c) => (
          <li key={c.field}>
            <b>{auditField(c.field)}:</b> {auditValue(c.old)} → {auditValue(c.new)}
          </li>
        ))}
      </ul>
    </div>
  );
}
function AuditTab({
  q,
  table,
  page,
  set,
}: {
  q: string;
  table: string;
  page: number;
  set: Setter;
}) {
  const fetchAudit = useServerFn(getAdminAudit);
  const audit = useQuery({
    queryKey: ["v1-admin-audit", q, table, page],
    queryFn: () => fetchAudit({ data: { ...(q ? { q } : {}), ...(table ? { table } : {}), page } }),
    retry: false,
  });
  return (
    <section className="space-y-3">
      <div className="grid grid-cols-2 gap-2 sm:flex sm:flex-wrap">
        <Input
          aria-label="Tìm nhật ký"
          placeholder="Tìm theo tên người"
          className="col-span-2 sm:max-w-xs"
          defaultValue={q}
          onChange={(e) => set({ q: e.target.value || undefined, page: undefined })}
        />
        <select
          aria-label="Lọc bảng dữ liệu"
          className={select}
          value={table}
          onChange={(e) => set({ table: e.target.value || undefined, page: undefined })}
        >
          {AUDIT_TABLES.map((t) => (
            <option key={t} value={t}>
              {t ? (TABLES[t] ?? t) : "Mọi loại thay đổi"}
            </option>
          ))}
        </select>
      </div>
      <OperationError error={audit.error instanceof Error ? audit.error.message : ""} />
      <div className="rounded-xl border bg-card">
        <Table className="stack-table">
          <TableHeader>
            <TableRow>
              <TableHead>Thời gian</TableHead>
              <TableHead>Người thực hiện</TableHead>
              <TableHead>Việc đã làm</TableHead>
              <TableHead>Thay đổi gì</TableHead>
              <TableHead>Lý do</TableHead>
            </TableRow>
          </TableHeader>
          <TableBody>
            {(audit.data?.rows ?? []).map((r) => (
              <TableRow key={r.id}>
                <TableCell data-label="Thời gian" className="whitespace-nowrap">
                  {new Date(r.created_at).toLocaleString("vi-VN")}
                </TableCell>
                <TableCell data-label="Người thực hiện">{r.actor_name ?? "Hệ thống"}</TableCell>
                <TableCell className="stack-title">{ACTIONS[r.action] ?? r.action}</TableCell>
                <TableCell>
                  {TABLES[r.table_name] ?? r.table_name}
                  <AuditChanges id={r.id} />
                </TableCell>
                <TableCell data-label="Lý do">{r.reason ?? "—"}</TableCell>
              </TableRow>
            ))}
          </TableBody>
        </Table>
      </div>
      <div className="flex gap-2">
        <Button
          size="sm"
          variant="outline"
          disabled={page <= 1}
          onClick={() => set({ page: page - 1 })}
        >
          Trang trước
        </Button>
        <Button
          size="sm"
          variant="outline"
          disabled={!audit.data?.more}
          onClick={() => set({ page: page + 1 })}
        >
          Trang sau
        </Button>
      </div>
    </section>
  );
}
