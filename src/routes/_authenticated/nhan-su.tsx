import { createFileRoute, Link } from "@tanstack/react-router";
import { useEffect, useState } from "react";
import { ChevronRight } from "lucide-react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { EmployeeDetails } from "@/components/EmployeeDetails";
import { listEmployees } from "@/lib/v1.functions";
import { can, type EmployeeInput } from "@/lib/access";
import { getStaffScores } from "@/lib/bonus-sheet.functions";
import { kpiNum, scoreKey, scoreTone, type StaffScore } from "@/lib/mykpi";
import { localDate } from "@/lib/performance";
import { useAuth } from "@/components/AuthProvider";
import { useStore } from "@/components/StoreContext";
import { EmployeeForm } from "@/components/EmployeeForm";
import { PageHeader } from "@/components/AppShell";
import { Help } from "@/components/Help";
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

const SCORE_TONE = {
  good: "bg-green-100 text-green-800",
  warn: "bg-amber-100 text-amber-800",
  bad: "bg-red-100 text-red-800",
} as const;
/** Same colours as the staff member's own card: full bonus / reduced / none. */
function ScoreBadge({ s }: { s: StaffScore | undefined }) {
  if (!s) return <span className="text-muted-foreground">—</span>;
  return (
    <span className="whitespace-nowrap">
      <span
        className={`rounded-full px-2.5 py-0.5 font-semibold tabular-nums ${s.has_checklist ? SCORE_TONE[scoreTone(s)] : "bg-muted"}`}
      >
        {kpiNum(s.score)}
      </span>
      {!s.has_checklist && (
        <span className="block pt-1 text-xs text-muted-foreground">chưa có checklist</span>
      )}
    </span>
  );
}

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
  // Same people who see the whole Bảng thưởng tháng: Quản lý and above of the store.
  const seesScores =
    !!access?.active &&
    (access.owner || access.stores.some((s) => can(access, "employees.read", s.id)));
  const month = localDate().slice(0, 7);
  const fetchScores = useServerFn(getStaffScores);
  const scoreArg = { month, ...(store && store !== "all" ? { store } : {}) };
  const scores = useQuery({
    queryKey: ["v1-staff-scores", access?.userId, scoreArg],
    queryFn: () => fetchScores({ data: scoreArg }),
    enabled: seesScores,
    retry: false,
  });
  // Search once typing pauses, not on every letter.
  const [text, setText] = useState(search.q ?? "");
  useEffect(() => {
    if (text === (search.q ?? "")) return;
    const t = setTimeout(() => {
      void navigate({ search: (prev) => ({ ...prev, q: text, page: 1 }), replace: true });
    }, 350);
    return () => clearTimeout(t);
  }, [text, search.q, navigate]);
  const [adding, setAdding] = useState(false);
  const [detail, setDetail] = useState<EmployeeInput | null>(null);
  const openDetail = (e: NonNullable<typeof rows.data>["employees"][number]) =>
    setDetail({
      ...e,
      phone: e.phone ?? "",
      position: e.position ?? "",
      start_date: e.start_date ?? "",
      date_of_birth: e.date_of_birth ?? "",
    });
  const [success, setSuccess] = useState("");
  const [inviteName, setInviteName] = useState("");
  const writable = access?.stores.filter((s) => can(access, "employees.manage", s.id)) ?? [];
  return (
    <>
      <PageHeader
        title="Nhân sự"
        desc="Danh sách và hồ sơ nhân viên"
        action={
          writable.length > 0 && (
            <Button
              onClick={() => {
                setSuccess("");
                setInviteName("");
                setAdding(true);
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
          {inviteName && (
            <>
              {" "}
              Muốn nhân viên đăng nhập: mở hồ sơ của họ và bấm{" "}
              <strong>Tạo tài khoản bằng số điện thoại</strong>.
            </>
          )}
        </p>
      )}
      <div className="mb-4 grid grid-cols-2 gap-2 sm:grid-cols-3 sm:gap-3">
        <Input
          className="col-span-2 sm:col-span-1"
          aria-label="Tìm nhân viên"
          placeholder="Tìm theo tên, mã nhân viên, số điện thoại…"
          value={text}
          onChange={(e) => {
            setText(e.target.value);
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
          {seesScores && (
            <div className="border-b px-4 py-1">
              {scores.error ? (
                <p className="py-2 text-sm text-muted-foreground">Chưa tải được điểm tháng này.</p>
              ) : (
                <Help title={`Điểm tháng ${Number(month.slice(5))} nghĩa là gì?`}>
                  <p>Điểm KPI tính đến hôm nay, tối đa 100. Quản lý trở lên không chấm điểm.</p>
                  <ul className="space-y-1">
                    <li>
                      <b className="text-green-800">Xanh</b>: đủ thưởng
                    </li>
                    <li>
                      <b className="text-amber-800">Vàng</b>: bị giảm thưởng
                    </li>
                    <li>
                      <b className="text-red-800">Đỏ</b>: mất thưởng
                    </li>
                    <li>
                      <b>Xám</b>: chưa có checklist
                    </li>
                  </ul>
                </Help>
              )}
            </div>
          )}
          <Table className="stack-table stack-fold">
            <TableHeader>
              <TableRow>
                <TableHead>Mã nhân viên</TableHead>
                <TableHead>Họ tên</TableHead>
                {seesScores && <TableHead>Điểm tháng {Number(month.slice(5))}</TableHead>}
                <TableHead>Cửa hàng</TableHead>
                <TableHead>Vị trí</TableHead>
                <TableHead>Trạng thái</TableHead>
                <TableHead>Thao tác</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {rows.data.employees.map((e) => (
                // On a phone the whole line opens the profile.
                <TableRow key={e.id} className="cursor-pointer" onClick={() => openDetail(e)}>
                  <TableCell data-label="Mã nhân viên">{e.employee_code}</TableCell>
                  <TableCell className="stack-title font-medium">
                    {e.full_name}
                    <span className="block text-sm font-normal text-muted-foreground md:hidden">
                      {[
                        e.position,
                        store === "all" &&
                          access?.stores.find((s) => s.id === e.store_id)?.store_name,
                      ]
                        .filter(Boolean)
                        .join(" · ") || "Chưa có vị trí"}
                      {e.status !== "active" && (
                        <span className="text-amber-700">
                          {e.status === "inactive" ? " · Tạm ngừng" : " · Đã nghỉ việc"}
                        </span>
                      )}
                    </span>
                  </TableCell>
                  {seesScores && (
                    <TableCell
                      className="stack-key"
                      data-label={`Điểm tháng ${Number(month.slice(5))}`}
                    >
                      {scores.isPending ? (
                        "…"
                      ) : (
                        <ScoreBadge s={scores.data?.[scoreKey(e.store_id, e.id)]} />
                      )}
                    </TableCell>
                  )}
                  <TableCell data-label="Cửa hàng">
                    {access?.stores.find((s) => s.id === e.store_id)?.store_name}
                  </TableCell>
                  <TableCell data-label="Vị trí">{e.position || "—"}</TableCell>
                  <TableCell data-label="Trạng thái">
                    {e.status === "active"
                      ? "Đang làm"
                      : e.status === "inactive"
                        ? "Tạm ngừng"
                        : "Đã nghỉ việc"}
                  </TableCell>
                  <TableCell className="stack-key">
                    <Button
                      variant="outline"
                      size="sm"
                      className="px-2 md:px-3"
                      aria-label={`${can(access, "employees.manage", e.store_id) ? "Xem / sửa" : "Xem hồ sơ"} ${e.full_name}`}
                      onClick={(ev) => {
                        ev.stopPropagation();
                        openDetail(e);
                      }}
                    >
                      <span className="hidden md:inline">
                        {can(access, "employees.manage", e.store_id) ? "Xem / sửa" : "Xem hồ sơ"}
                      </span>
                      <ChevronRight aria-hidden className="md:hidden" />
                    </Button>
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
      {adding && (
        <EmployeeForm
          employee={null}
          storeId={store !== "all" ? store : (writable[0]?.id ?? "")}
          onClose={() => {
            setAdding(false);
          }}
          onSaved={(saved) => {
            setAdding(false);
            setSuccess("Đã lưu hồ sơ nhân viên.");
            setInviteName(saved.created ? saved.full_name : "");
          }}
        />
      )}
    </>
  );
}
