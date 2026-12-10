import { createFileRoute, Link } from "@tanstack/react-router";
import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { EmployeeDetails } from "@/components/EmployeeDetails";
import { listEmployees } from "@/lib/v1.functions";
import { can, type EmployeeInput } from "@/lib/access";
import { useAuth } from "@/components/AuthProvider";
import { useStore } from "@/components/StoreContext";
import { EmployeeForm } from "@/components/EmployeeForm";
import { PageHeader } from "@/components/AppShell";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import {
  Table,
  TableHeader,
  TableHead,
  TableRow,
  TableBody,
  TableCell,
} from "@/components/ui/table";

export const Route = createFileRoute("/_authenticated/nhan-su")({
  validateSearch: z.object({
    q: z.string().optional(),
    status: z.string().optional(),
    type: z.string().optional(),
    page: z.number().optional(),
  }),
  head: () => ({
    meta: [
      { title: "Nhân sự — Brewsip Staff" },
      { name: "description", content: "Nhân sự · Hệ thống quản lý nhân sự Brewsip Coffee" },
      { property: "og:title", content: "Nhân sự — Brewsip Staff" },
      { property: "og:description", content: "Nhân sự · Hệ thống quản lý nhân sự Brewsip Coffee" },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: Employees,
});

function Employees() {
  const search = Route.useSearch();
  const navigate = Route.useNavigate();
  const { access } = useAuth();
  const { store } = useStore();
  const fetchList = useServerFn(listEmployees);
  const page = Math.max(1, Math.floor(search.page ?? 1));
  const data: Parameters<typeof fetchList>[0]["data"] = {
    ...(store && store !== "all" ? { store } : {}),
    ...(search.q ? { q: search.q } : {}),
    ...(search.status === "active" || search.status === "inactive" || search.status === "resigned"
      ? { status: search.status }
      : {}),
    ...(search.type === "part_time" || search.type === "full_time" ? { type: search.type } : {}),
    page,
  };
  const rows = useQuery({
    queryKey: ["v1-employees", access?.userId, data],
    queryFn: () => fetchList({ data }),
    enabled: !!access,
    retry: false,
  });
  const [edit, setEdit] = useState<EmployeeInput | null | undefined>(undefined);
  const [detail, setDetail] = useState<EmployeeInput | null>(null);
  const [success, setSuccess] = useState("");
  const [inviteName, setInviteName] = useState("");
  const writable = access?.stores.filter((s) => can(access, "employees.manage", s.id)) ?? [];
  return (
    <>
      <PageHeader
        title="Nhân sự"
        desc="Hồ sơ nhân viên theo cửa hàng; nghỉ việc được lưu lịch sử."
        action={
          writable.length > 0 && (
            <Button
              onClick={() => {
                setSuccess("");
                setInviteName("");
                setEdit(null);
              }}
            >
              Thêm nhân viên
            </Button>
          )
        }
      />
      {success && (
        <p role="status" className="mb-4 rounded-lg bg-muted p-3 text-sm">
          {success}
          {inviteName && access?.owner && (
            <>
              {" "}
              <Link
                to="/cai-dat"
                search={{ tab: "accounts", q: inviteName }}
                className="font-medium text-primary underline"
              >
                Mời nhân viên này đăng nhập →
              </Link>
            </>
          )}
        </p>
      )}
      <div className="mb-4 grid gap-3 sm:grid-cols-3">
        <Input
          aria-label="Tìm nhân viên"
          placeholder="Tìm theo họ tên…"
          value={search.q ?? ""}
          onChange={(e) => {
            void navigate({
              search: (prev) => ({ ...prev, q: e.target.value, page: 1 }),
              replace: true,
            });
          }}
        />
        <select
          aria-label="Lọc trạng thái"
          className="h-10 rounded-md border bg-background px-3"
          value={search.status ?? ""}
          onChange={(e) => {
            void navigate({ search: (prev) => ({ ...prev, status: e.target.value, page: 1 }) });
          }}
        >
          <option value="">Tất cả trạng thái</option>
          <option value="active">Đang làm</option>
          <option value="inactive">Tạm ngừng</option>
          <option value="resigned">Đã nghỉ việc</option>
        </select>
        <select
          aria-label="Lọc loại hợp đồng"
          className="h-10 rounded-md border bg-background px-3"
          value={search.type ?? ""}
          onChange={(e) => {
            void navigate({ search: (prev) => ({ ...prev, type: e.target.value, page: 1 }) });
          }}
        >
          <option value="">Tất cả loại hợp đồng</option>
          <option value="part_time">Part-time</option>
          <option value="full_time">Full-time</option>
        </select>
      </div>
      {rows.isPending ? (
        <p role="status">Đang tải nhân sự…</p>
      ) : rows.error ? (
        <div role="alert">
          <p>{rows.error.message}</p>
          <Button
            variant="outline"
            onClick={() => {
              void rows.refetch();
            }}
          >
            Thử lại
          </Button>
        </div>
      ) : !rows.data?.employees.length ? (
        <p className="rounded-xl border bg-card p-8 text-center text-muted-foreground">
          Không có nhân viên phù hợp.
        </p>
      ) : (
        <div className="rounded-xl border bg-card">
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>Mã nhân viên</TableHead>
                <TableHead>Họ tên</TableHead>
                <TableHead>Cửa hàng</TableHead>
                <TableHead>Vị trí</TableHead>
                <TableHead>Trạng thái</TableHead>
                <TableHead>Thao tác</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {rows.data.employees.map((e) => (
                <TableRow key={e.id}>
                  <TableCell>{e.employee_code}</TableCell>
                  <TableCell>{e.full_name}</TableCell>
                  <TableCell>
                    {access?.stores.find((s) => s.id === e.store_id)?.store_name}
                  </TableCell>
                  <TableCell>{e.position || "—"}</TableCell>
                  <TableCell>
                    {e.status === "active"
                      ? "Đang làm"
                      : e.status === "inactive"
                        ? "Tạm ngừng"
                        : "Đã nghỉ việc"}
                  </TableCell>
                  <TableCell>
                    <Button
                      variant="ghost"
                      size="sm"
                      onClick={() =>
                        setDetail({
                          ...e,
                          phone: e.phone ?? "",
                          position: e.position ?? "",
                          start_date: e.start_date ?? "",
                        })
                      }
                    >
                      Chi tiết
                    </Button>
                    {can(access, "employees.manage", e.store_id) && (
                      <Button
                        variant="outline"
                        size="sm"
                        onClick={() =>
                          setEdit({
                            ...e,
                            phone: e.phone ?? "",
                            position: e.position ?? "",
                            start_date: e.start_date ?? "",
                            date_of_birth: e.date_of_birth ?? "",
                          })
                        }
                      >
                        Chỉnh sửa
                      </Button>
                    )}
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </div>
      )}
      {rows.data && (
        <div className="mt-4 flex items-center justify-between gap-2 text-sm">
          <span>
            {rows.data.count} nhân viên · Trang {page}
          </span>
          <div className="flex gap-2">
            <Button
              variant="outline"
              disabled={page <= 1}
              onClick={() => {
                void navigate({ search: (prev) => ({ ...prev, page: page - 1 }) });
              }}
            >
              Trang trước
            </Button>
            <Button
              variant="outline"
              disabled={page * 25 >= rows.data.count}
              onClick={() => {
                void navigate({ search: (prev) => ({ ...prev, page: page + 1 }) });
              }}
            >
              Trang sau
            </Button>
          </div>
        </div>
      )}
      {detail && <EmployeeDetails employee={detail} onClose={() => setDetail(null)} />}
      {edit !== undefined && (
        <EmployeeForm
          employee={edit}
          storeId={store !== "all" ? store : (writable[0]?.id ?? "")}
          onClose={() => {
            setEdit(undefined);
          }}
          onSaved={(saved) => {
            setEdit(undefined);
            setSuccess("Đã lưu hồ sơ nhân viên.");
            setInviteName(saved.created ? saved.full_name : "");
          }}
        />
      )}
    </>
  );
}
