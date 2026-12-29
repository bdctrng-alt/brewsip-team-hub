import { useState, type FormEvent } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useAuth } from "./AuthProvider";
import {
  BIRTH_MAX,
  BIRTH_MIN,
  can,
  employeeInput,
  needsContact,
  needsContract,
  POSITIONS,
  START_MAX,
  START_MIN,
  validPhone,
  type EmployeeInput,
} from "@/lib/access";
import { saveEmployee } from "@/lib/v1.functions";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { Label } from "./ui/label";
import { ConfirmButton } from "./ConfirmButton";
import { Dialog, DialogContent, DialogTitle, DialogDescription } from "./ui/dialog";

export type SavedEmployee = { full_name: string; created: boolean; employee: EmployeeInput };

/** "Thêm nhân viên" dialog. Editing an existing person happens inside the profile (EmployeeDetails). */
export function EmployeeForm({
  employee,
  storeId,
  onClose,
  onSaved,
}: {
  employee: EmployeeInput | null;
  storeId: string;
  onClose: () => void;
  onSaved: (saved: SavedEmployee) => void;
}) {
  const [busy, setBusy] = useState(false);
  return (
    <Dialog
      open
      onOpenChange={(open) => {
        if (!open && !busy) onClose();
      }}
    >
      <DialogContent className="max-h-[90vh] overflow-y-auto">
        <DialogTitle>{employee ? "Sửa hồ sơ nhân viên" : "Thêm nhân viên"}</DialogTitle>
        <DialogDescription>
          Lương nhập sau khi lưu: mở hồ sơ nhân viên, bấm “Nhập lương khởi điểm”.
        </DialogDescription>
        <EmployeeFields
          employee={employee}
          storeId={storeId}
          onSaved={onSaved}
          onBusyChange={setBusy}
        />
      </DialogContent>
    </Dialog>
  );
}

/** The profile fields as a form, without a dialog around them (also used in place inside the profile). */
export function EmployeeFields({
  employee,
  storeId,
  onSaved,
  onCancel,
  onBusyChange,
}: {
  employee: EmployeeInput | null;
  storeId: string;
  onSaved: (saved: SavedEmployee) => void;
  onCancel?: () => void;
  onBusyChange?: (busy: boolean) => void;
}) {
  const { access } = useAuth();
  const [form, setForm] = useState<EmployeeInput>(
    // Older profiles can have no phone or position in the database.
    (employee && {
      ...employee,
      phone: employee.phone ?? "",
      position: employee.position ?? "",
    }) ?? {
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
  const contactRequired = needsContact(form);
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
      onSaved({ full_name: form.full_name.trim(), created: !employee, employee: form });
    },
  });
  function submit(event?: FormEvent) {
    event?.preventDefault();
    const parsed = employeeInput.safeParse(form);
    if (!parsed.success) {
      setValidation(validationMessage(form));
      return;
    }
    setValidation("");
    onBusyChange?.(true);
    mutation.mutate(parsed.data, { onSettled: () => onBusyChange?.(false) });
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
      {type === "date" ? (
        <DateInput
          id={key}
          value={form[key] ?? ""}
          onChange={(v) => setForm({ ...form, [key]: v })}
        />
      ) : (
        <Input
          id={key}
          type={type}
          required={required}
          value={form[key] ?? ""}
          onChange={(e) => setForm({ ...form, [key]: e.target.value })}
        />
      )}
    </div>
  );
  return (
    <form onSubmit={submit} className="space-y-4">
      {!isNew && (
        <div className="space-y-1">
          <Label htmlFor="employee_code">Mã nhân viên</Label>
          <Input id="employee_code" value={form.employee_code} readOnly disabled />
        </div>
      )}
      {field("full_name", "Họ tên", "text", true)}
      {field("phone", "Số điện thoại", "tel", contactRequired)}
      {field("date_of_birth", "Ngày sinh", "date")}
      <div className="space-y-1">
        <Label htmlFor="position">
          Vị trí{contactRequired && <span className="text-destructive"> *</span>}
        </Label>
        <select
          id="position"
          className="h-10 w-full rounded-md border bg-background px-3"
          required={contactRequired}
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
            required={contactRequired}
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
      {needsContract(form.position) && (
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
      )}
      {!isNew && (
        <div>
          <Label htmlFor="employee-status">Trạng thái</Label>
          <select
            id="employee-status"
            className="mt-1 h-10 w-full rounded-md border bg-background px-3"
            disabled={employee?.status === "resigned"}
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
          {employee?.status === "resigned" ? (
            <p className="mt-1 text-xs text-muted-foreground">
              Muốn cho quay lại làm, bấm "Cho quay lại làm" trong hồ sơ (chỉ Owner hoặc Partner).
            </p>
          ) : (
            form.status === "resigned" && (
              <p className="mt-1 text-xs text-muted-foreground">
                Khi lưu "Đã nghỉ việc", tài khoản đăng nhập của người này sẽ bị khóa.
              </p>
            )
          )}
        </div>
      )}
      {(validation || mutation.error) && (
        <p role="alert" className="text-sm text-destructive">
          {validation || mutation.error?.message}
        </p>
      )}
      <div className="flex gap-2">
        {form.status === "resigned" && employee && employee.status !== "resigned" ? (
          <ConfirmButton
            label="Lưu hồ sơ"
            title={`Cho ${form.full_name.trim() || "người này"} nghỉ việc?`}
            disabled={mutation.isPending}
            onConfirm={() => submit()}
          >
            <p>Tài khoản đăng nhập của người này bị khóa ngay sau khi lưu.</p>
            <p>Muốn cho quay lại làm, chỉ Owner hoặc Partner mở lại được.</p>
          </ConfirmButton>
        ) : (
          <Button type="submit" className="flex-1" disabled={mutation.isPending}>
            {mutation.isPending ? "Đang lưu…" : "Lưu hồ sơ"}
          </Button>
        )}
        {onCancel && (
          <Button type="button" variant="outline" disabled={mutation.isPending} onClick={onCancel}>
            Hủy
          </Button>
        )}
      </div>
    </form>
  );
}

/**
 * Date box that looks empty when nothing is entered. Safari shows today's date in an empty
 * date box, which made a blank birthday look like it was set to today.
 */
function DateInput({
  id,
  value,
  onChange,
}: {
  id: string;
  value: string;
  onChange: (value: string) => void;
}) {
  const [focused, setFocused] = useState(false);
  const empty = !value;
  const hide = empty && !focused;
  return (
    <div className="relative flex gap-2">
      <div className="relative flex-1">
        <Input
          id={id}
          type="date"
          value={value}
          className={hide ? "[&::-webkit-datetime-edit]:opacity-0" : undefined}
          onFocus={() => setFocused(true)}
          onBlur={() => setFocused(false)}
          onChange={(e) => onChange(e.target.value)}
        />
        {hide && (
          <span
            aria-hidden
            className="pointer-events-none absolute inset-y-0 left-3 flex items-center text-sm text-muted-foreground"
          >
            Chưa nhập
          </span>
        )}
      </div>
      {!empty && (
        <Button type="button" variant="ghost" size="sm" onClick={() => onChange("")}>
          Xóa
        </Button>
      )}
    </div>
  );
}

const showDate = (v: string) => v.split("-").reverse().join("/");

function validationMessage(form: EmployeeInput) {
  if (!form.full_name.trim()) return "Nhập họ tên.";
  if (needsContact(form) && !validPhone(form.phone))
    return "Nhập số điện thoại hợp lệ (ít nhất 9 chữ số).";
  if (needsContact(form) && !form.position.trim()) return "Chọn vị trí.";
  if (!form.store_id) return "Chọn cửa hàng.";
  const dob = form.date_of_birth ?? "";
  if (dob && (dob < BIRTH_MIN || dob > BIRTH_MAX))
    return `Ngày sinh ${showDate(dob)} không hợp lệ: năm sinh phải từ 1940 đến 2015. Kiểm tra lại năm (4 chữ số, ví dụ 2008).`;
  const start = form.start_date ?? "";
  if (start && (start < START_MIN || start > START_MAX))
    return `Ngày bắt đầu làm ${showDate(start)} không hợp lệ. Kiểm tra lại năm (4 chữ số, ví dụ 2025).`;
  return "Kiểm tra lại ngày tháng đã nhập.";
}
