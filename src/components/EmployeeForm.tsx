import { useState, type FormEvent } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useAuth } from "./AuthProvider";
import { can, employeeInput, POSITIONS, type EmployeeInput } from "@/lib/access";
import { saveEmployee } from "@/lib/v1.functions";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { Label } from "./ui/label";
import { Dialog, DialogContent, DialogTitle, DialogDescription } from "./ui/dialog";

export function EmployeeForm({
  employee,
  storeId,
  onClose,
  onSaved,
}: {
  employee: EmployeeInput | null;
  storeId: string;
  onClose: () => void;
  onSaved: (saved: { full_name: string; created: boolean }) => void;
}) {
  const { access } = useAuth();
  const [form, setForm] = useState<EmployeeInput>(
    employee ?? {
      employee_code: "",
      full_name: "",
      phone: "",
      position: "",
      employment_type: "part_time",
      store_id: storeId,
      start_date: "",
      date_of_birth: "",
      status: "active",
    },
  );
  const isNew = !employee;
  const [otherPosition, setOtherPosition] = useState(
    !!employee?.position && !POSITIONS.includes(employee.position),
  );
  const [validation, setValidation] = useState("");
  const save = useServerFn(saveEmployee);
  const client = useQueryClient();
  const mutation = useMutation({
    throwOnError: false,
    mutationFn: async (data: EmployeeInput) => {
      try {
        await save({ data });
        return { saved: true, error: "" };
      } catch (error) {
        return {
          saved: false,
          error: error instanceof Error ? error.message : "Không lưu được hồ sơ.",
        };
      }
    },
    onSuccess: async (result) => {
      if (!result.saved) {
        setValidation(result.error);
        return;
      }
      await Promise.all([
        client.invalidateQueries({ queryKey: ["v1-employees"] }),
        client.invalidateQueries({ queryKey: ["v1-dashboard"] }),
      ]);
      onSaved({ full_name: form.full_name.trim(), created: !employee });
    },
  });
  function submit(event: FormEvent) {
    event.preventDefault();
    const parsed = employeeInput.safeParse(form);
    if (!parsed.success) {
      setValidation(validationMessage(form, isNew));
      return;
    }
    setValidation("");
    mutation.mutate(parsed.data);
  }
  const field = (
    key: "employee_code" | "full_name" | "phone" | "start_date" | "date_of_birth",
    label: string,
    type = "text",
    required = false,
  ) => (
    <div className="space-y-1">
      <Label htmlFor={key}>
        {label}
        {required && <span className="text-destructive"> *</span>}
      </Label>
      <Input
        id={key}
        type={type}
        required={required}
        value={form[key] ?? ""}
        onChange={(e) => setForm({ ...form, [key]: e.target.value })}
      />
    </div>
  );
  return (
    <Dialog
      open
      onOpenChange={(open) => {
        if (!open && !mutation.isPending) onClose();
      }}
    >
      <DialogContent className="max-h-[90vh] overflow-y-auto">
        <DialogTitle>{employee ? "Chỉnh sửa nhân viên" : "Thêm nhân viên"}</DialogTitle>
        <DialogDescription>
          Hồ sơ có thể được tạo trước khi có tài khoản. Không nhập thông tin lương.
        </DialogDescription>
        <form onSubmit={submit} className="space-y-4">
          {isNew ? (
            <p className="rounded-md bg-muted px-3 py-2 text-sm text-muted-foreground">
              Mã nhân viên sẽ được tạo tự động (NV0001, NV0002…).
            </p>
          ) : (
            field("employee_code", "Mã nhân viên", "text", true)
          )}
          {field("full_name", "Họ tên", "text", true)}
          {field("phone", "Số điện thoại", "tel", true)}
          {field("date_of_birth", "Ngày sinh", "date")}
          <div className="space-y-1">
            <Label htmlFor="position">
              Vị trí<span className="text-destructive"> *</span>
            </Label>
            <select
              id="position"
              className="h-10 w-full rounded-md border bg-background px-3"
              required
              value={otherPosition ? "__other" : form.position}
              onChange={(e) => {
                const other = e.target.value === "__other";
                setOtherPosition(other);
                setForm({ ...form, position: other ? "" : e.target.value });
              }}
            >
              <option value="">Chọn vị trí</option>
              {POSITIONS.map((p) => (
                <option key={p} value={p}>
                  {p}
                </option>
              ))}
              <option value="__other">Khác…</option>
            </select>
            {otherPosition && (
              <Input
                aria-label="Vị trí khác"
                placeholder="Nhập vị trí"
                required
                value={form.position}
                onChange={(e) => setForm({ ...form, position: e.target.value })}
              />
            )}
          </div>
          {field("start_date", "Ngày bắt đầu làm", "date")}
          <div>
            <Label htmlFor="employee-store">Cửa hàng</Label>
            <select
              id="employee-store"
              className="mt-1 h-10 w-full rounded-md border bg-background px-3"
              value={form.store_id}
              disabled={!!employee && !access?.owner}
              onChange={(e) => setForm({ ...form, store_id: e.target.value })}
            >
              <option value="">Chọn cửa hàng</option>
              {access?.stores
                .filter((s) => can(access, "employees.manage", s.id))
                .map((s) => (
                  <option key={s.id} value={s.id}>
                    {s.store_name}
                  </option>
                ))}
            </select>
          </div>
          <div>
            <Label htmlFor="employment-type">Loại hợp đồng</Label>
            <select
              id="employment-type"
              className="mt-1 h-10 w-full rounded-md border bg-background px-3"
              value={form.employment_type}
              onChange={(e) =>
                setForm({
                  ...form,
                  employment_type: e.target.value === "full_time" ? "full_time" : "part_time",
                })
              }
            >
              <option value="part_time">Part-time</option>
              <option value="full_time">Full-time</option>
            </select>
          </div>
          {!isNew && (
            <div>
              <Label htmlFor="employee-status">Trạng thái</Label>
              <select
                id="employee-status"
                className="mt-1 h-10 w-full rounded-md border bg-background px-3"
                value={form.status}
                onChange={(e) =>
                  setForm({
                    ...form,
                    status:
                      e.target.value === "resigned"
                        ? "resigned"
                        : e.target.value === "inactive"
                          ? "inactive"
                          : "active",
                  })
                }
              >
                <option value="active">Đang làm</option>
                <option value="inactive">Tạm ngừng</option>
                <option value="resigned">Đã nghỉ việc</option>
              </select>
            </div>
          )}
          {(validation || mutation.error) && (
            <p role="alert" className="text-sm text-destructive">
              {validation || mutation.error?.message}
            </p>
          )}
          <Button type="submit" className="w-full" disabled={mutation.isPending}>
            {mutation.isPending ? "Đang lưu…" : "Lưu hồ sơ"}
          </Button>
        </form>
      </DialogContent>
    </Dialog>
  );
}

function validationMessage(form: EmployeeInput, isNew: boolean) {
  if (!form.full_name.trim()) return "Nhập họ tên.";
  if (!/^\+?[0-9 .-]{9,20}$/.test(form.phone.trim()))
    return "Nhập số điện thoại hợp lệ (ít nhất 9 chữ số).";
  if (!form.position.trim()) return "Chọn vị trí.";
  if (!form.store_id) return "Chọn cửa hàng.";
  if (!isNew && !form.employee_code.trim()) return "Mã nhân viên không được để trống.";
  return "Kiểm tra lại ngày tháng đã nhập.";
}
