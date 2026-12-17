import { useServerFn } from "@tanstack/react-start";
import { useQuery } from "@tanstack/react-query";
import { useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { getEmployeeHistory } from "@/lib/v1.functions";
import { getCompensation, saveCompensation } from "@/lib/raise.functions";
import { ROLE_LABEL, SOURCE_LABEL, formatVnd } from "@/lib/raise";
import { Input } from "./ui/input";
import { Label } from "./ui/label";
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
        {employee.id && <SalarySection employeeId={employee.id} />}
        <h2 className="font-semibold">Các lần đổi trạng thái</h2>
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
                  {!h.old_status
                    ? `Tạo hồ sơ (${statusText(h.new_status)})`
                    : h.old_status === h.new_status
                      ? "Cập nhật hồ sơ"
                      : `${statusText(h.old_status)} → ${statusText(h.new_status)}`}
                </p>
              </li>
            ))}
          </ul>
        ) : (
          <p className="text-sm text-muted-foreground">Chưa có thay đổi nào.</p>
        )}
      </DialogContent>
    </Dialog>
  );
}

const pay = (base: number | null, hourly: number | null) =>
  [
    hourly !== null ? `${formatVnd(hourly)}/giờ` : "",
    base !== null ? `${formatVnd(base)}/tháng` : "",
  ]
    .filter(Boolean)
    .join(" · ") || "—";

/**
 * N1: salary of one employee. The database decides who sees it (Owner; Operating Partner and
 * Partner of the store; Manager with the Owner's tick; the person themself) and who may change it
 * (Owner; Partner of the store for lower roles, never themself). Every change is kept in history.
 */
function SalarySection({ employeeId }: { employeeId: string }) {
  const { access } = useAuth();
  const load = useServerFn(getCompensation);
  const q = useQuery({
    queryKey: ["v1-compensation", access?.userId, employeeId],
    queryFn: () => load({ data: { employee_id: employeeId } }),
    enabled: !!access,
    retry: false,
  });
  const [editing, setEditing] = useState(false);
  if (q.isPending) return <p role="status">Đang tải lương…</p>;
  if (q.error) return <p role="alert">{q.error.message}</p>;
  const c = q.data;
  if (!c) return null;
  return (
    <section aria-label="Lương" className="space-y-2">
      <h2 className="font-semibold">Lương</h2>
      <p className="text-sm">
        Hiện tại:{" "}
        <strong>
          {c.current ? pay(c.current.base_salary, c.current.hourly_rate) : "Chưa nhập"}
        </strong>
      </p>
      {c.can_edit && !editing && (
        <Button variant="outline" size="sm" onClick={() => setEditing(true)}>
          {c.current ? "Sửa lương" : "Nhập lương khởi điểm"}
        </Button>
      )}
      {editing && (
        <SalaryForm employeeId={employeeId} current={c.current} onDone={() => setEditing(false)} />
      )}
      {c.history.length > 0 && (
        <details className="text-sm">
          <summary className="cursor-pointer">Lịch sử lương ({c.history.length})</summary>
          <ul className="mt-2 space-y-2">
            {c.history.map((h) => (
              <li key={h.id} className="rounded-lg bg-muted p-3">
                <p>
                  {SOURCE_LABEL[h.source]}:{" "}
                  {h.old_base_salary !== null || h.old_hourly_rate !== null
                    ? `${pay(h.old_base_salary, h.old_hourly_rate)} → `
                    : ""}
                  <strong>{pay(h.base_salary, h.hourly_rate)}</strong>
                </p>
                <p className="text-xs text-muted-foreground">
                  Áp dụng từ {new Date(h.effective_date).toLocaleDateString("vi-VN")} · Người cập
                  nhật: {h.changed_by_name ?? "Hệ thống"}
                  {h.changed_by_role
                    ? ` (${ROLE_LABEL[h.changed_by_role] ?? h.changed_by_role})`
                    : ""}{" "}
                  · {new Date(h.created_at).toLocaleString("vi-VN")}
                  {h.note ? ` · ${h.note}` : ""}
                </p>
              </li>
            ))}
          </ul>
        </details>
      )}
    </section>
  );
}

function SalaryForm({
  employeeId,
  current,
  onDone,
}: {
  employeeId: string;
  current: { base_salary: number | null; hourly_rate: number | null } | null;
  onDone: () => void;
}) {
  const save = useServerFn(saveCompensation);
  const client = useQueryClient();
  const [hourly, setHourly] = useState(
    current?.hourly_rate != null ? String(current.hourly_rate) : "",
  );
  const [base, setBase] = useState(current?.base_salary != null ? String(current.base_salary) : "");
  const [date, setDate] = useState("");
  const [note, setNote] = useState("");
  const [error, setError] = useState("");
  const num = (v: string) => (v.trim() === "" ? null : Number(v.replace(/\D/g, "")));
  const m = useMutation({
    mutationFn: async () => {
      try {
        await save({
          data: {
            employee_id: employeeId,
            hourly_rate: num(hourly),
            base_salary: num(base),
            effective_date: date,
            note,
          },
        });
        return "";
      } catch (e) {
        return e instanceof Error ? e.message : "Không lưu được lương.";
      }
    },
    onSuccess: async (err) => {
      setError(err);
      if (err) return;
      await Promise.all(
        ["v1-compensation", "v1-raises", "v1-my-pay"].map((k) =>
          client.invalidateQueries({ queryKey: [k] }),
        ),
      );
      onDone();
    },
  });
  return (
    <form
      className="space-y-3 rounded-lg border p-3"
      onSubmit={(e) => {
        e.preventDefault();
        m.mutate();
      }}
    >
      <div className="grid gap-3 sm:grid-cols-2">
        <div>
          <Label htmlFor={`pay-h-${employeeId}`}>Lương theo giờ (đ)</Label>
          <Input
            id={`pay-h-${employeeId}`}
            inputMode="numeric"
            value={hourly}
            onChange={(e) => setHourly(e.target.value)}
          />
        </div>
        <div>
          <Label htmlFor={`pay-b-${employeeId}`}>Lương tháng (đ)</Label>
          <Input
            id={`pay-b-${employeeId}`}
            inputMode="numeric"
            value={base}
            onChange={(e) => setBase(e.target.value)}
          />
        </div>
        <div>
          <Label htmlFor={`pay-d-${employeeId}`}>Áp dụng từ ngày (trống = hôm nay)</Label>
          <Input
            id={`pay-d-${employeeId}`}
            type="date"
            value={date}
            onChange={(e) => setDate(e.target.value)}
          />
        </div>
        <div>
          <Label htmlFor={`pay-n-${employeeId}`}>Ghi chú</Label>
          <Input
            id={`pay-n-${employeeId}`}
            maxLength={2000}
            value={note}
            onChange={(e) => setNote(e.target.value)}
          />
        </div>
      </div>
      {error && <p role="alert">{error}</p>}
      <div className="flex gap-2">
        <Button type="submit" disabled={m.isPending || (!hourly.trim() && !base.trim())}>
          Lưu lương
        </Button>
        <Button type="button" variant="ghost" onClick={onDone}>
          Hủy
        </Button>
      </div>
    </form>
  );
}

function statusText(s: string | null | undefined) {
  return s === "active"
    ? "Đang làm"
    : s === "inactive"
      ? "Tạm ngừng"
      : s === "resigned"
        ? "Đã nghỉ việc"
        : (s ?? "—");
}
