import { useServerFn } from "@tanstack/react-start";
import { useQuery } from "@tanstack/react-query";
import { getEmployeeHistory } from "@/lib/v1.functions";
import type { EmployeeInput } from "@/lib/access";
import { useAuth } from "./AuthProvider";
import { Dialog, DialogContent, DialogTitle, DialogDescription } from "./ui/dialog";
import { Button } from "./ui/button";
export function EmployeeDetails({
  employee,
  onClose,
}: {
  employee: EmployeeInput;
  onClose: () => void;
}) {
  const loadHistory = useServerFn(getEmployeeHistory);
  const { access } = useAuth();
  const history = useQuery({
    queryKey: ["v1-employees", "history", access?.userId, employee.id],
    queryFn: () => loadHistory({ data: { id: employee.id! } }),
    enabled: !!employee.id && !!access,
    retry: false,
  });
  return (
    <Dialog
      open
      onOpenChange={(open) => {
        if (!open) onClose();
      }}
    >
      <DialogContent className="max-h-[90vh] overflow-y-auto">
        <DialogTitle>{employee.full_name}</DialogTitle>
        <DialogDescription>Mã nhân viên {employee.employee_code}</DialogDescription>
        <dl className="grid grid-cols-2 gap-3 text-sm">
          <dt>Cửa hàng</dt>
          <dd>{access?.stores.find((s) => s.id === employee.store_id)?.store_name}</dd>
          <dt>Điện thoại</dt>
          <dd>{employee.phone || "—"}</dd>
          <dt>Ngày sinh</dt>
          <dd>{employee.date_of_birth || "—"}</dd>
          <dt>Vị trí</dt>
          <dd>{employee.position || "—"}</dd>
          <dt>Hợp đồng</dt>
          <dd>{employee.employment_type === "part_time" ? "Part-time" : "Full-time"}</dd>
          <dt>Ngày bắt đầu</dt>
          <dd>{employee.start_date || "—"}</dd>
          <dt>Trạng thái</dt>
          <dd>
            {employee.status === "active"
              ? "Đang làm"
              : employee.status === "inactive"
                ? "Tạm ngừng"
                : "Đã nghỉ việc"}
          </dd>
        </dl>
        <h2 className="font-semibold">Lịch sử trạng thái</h2>
        {history.isPending ? (
          <p role="status">Đang tải lịch sử…</p>
        ) : history.error ? (
          <div role="alert">
            <p>{history.error.message}</p>
            <Button
              variant="outline"
              onClick={() => {
                void history.refetch();
              }}
            >
              Thử lại
            </Button>
          </div>
        ) : history.data?.length ? (
          <ul className="space-y-2 text-sm">
            {history.data.map((h) => (
              <li key={h.id} className="rounded-lg bg-muted p-3">
                <time>{new Date(h.created_at).toLocaleString("vi-VN")}</time>
                <p>
                  {h.action} · {h.old_status || "—"} → {h.new_status || "—"}
                </p>
              </li>
            ))}
          </ul>
        ) : (
          <p className="text-sm text-muted-foreground">Chưa có lịch sử được phép xem.</p>
        )}
      </DialogContent>
    </Dialog>
  );
}
