import { useState } from "react";
import { Link } from "@tanstack/react-router";
import { useServerFn } from "@tanstack/react-start";
import { can } from "@/lib/access";
import { type Slot } from "@/lib/checklist";
import { MISTAKES, type MistakeInput, type MistakeKind } from "@/lib/customer-mistake";
import { saveMistake } from "@/lib/customer-mistake.functions";
import { createViolation } from "@/lib/performance.functions";
import { localDate, reportGroups, type Rule } from "@/lib/performance";
import { cn } from "@/lib/utils";
import { useAuth } from "./AuthProvider";
import { usePerformanceWrite } from "./PerformanceUI";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { Label } from "./ui/label";
import { Textarea } from "./ui/textarea";

const SHIFT: Record<Slot, string> = { morning: "Sáng", afternoon: "Chiều", evening: "Tối" };

/** "Lập biên bản": pick the person, tap the fault, save. The day is today and the story is optional. */
export function ReportForm({
  store,
  rules,
  employees,
  reportable,
  onSaved,
}: {
  store: string;
  rules: Rule[];
  employees: { id: string; store_id: string; full_name: string }[];
  /** Cấp dưới không lập biên bản cho cấp trên: only these ids are offered (null = no filter). */
  reportable?: string[] | null;
  /** With the id of the report where it is known, to open it. */
  onSaved: (id?: string) => void;
}) {
  const { access } = useAuth();
  const today = localDate();
  const [employee, setEmployee] = useState("");
  const [rule, setRule] = useState("");
  const [date, setDate] = useState(today);
  const [text, setText] = useState("");
  const { groups, attendance } = reportGroups(rules, store);
  const person = employees.find((v) => v.id === employee);
  const picked = rules.find((v) => v.id === rule);
  const action = useServerFn(createViolation);
  const m = usePerformanceWrite(
    (data: Parameters<typeof action>[0]["data"]) => action({ data }),
    (r) => onSaved(r.id),
  );
  // A mistake with a customer costs the bonus of its own shift only, so the shift has to be known.
  const fault = picked?.customer_fault;
  const customer = fault === "manager" || fault === "customer" ? fault : null;
  const [kind, setKind] = useState<MistakeKind | "">("");
  const [slot, setSlot] = useState<Slot | "">("");
  const mistake = useServerFn(saveMistake);
  const c = usePerformanceWrite(
    (data: MistakeInput) => mistake({ data }),
    () => onSaved(),
  );
  const pending = m.isPending || c.isPending;
  const chips = <K extends string>(
    name: string,
    all: Record<K, string>,
    value: K | "",
    set: (k: K) => void,
  ) =>
    (Object.keys(all) as K[]).map((k) => (
      <label
        key={k}
        className={cn(
          "flex min-h-11 cursor-pointer items-center gap-2 rounded-lg border bg-card px-3 text-sm",
          value === k && "border-primary ring-1 ring-primary",
        )}
      >
        <input type="radio" name={name} required checked={value === k} onChange={() => set(k)} />
        {all[k]}
      </label>
    ));
  const choice = (r: Rule) => (
    <label
      key={r.id}
      className={cn(
        "flex min-h-11 cursor-pointer items-center gap-3 rounded-lg border px-3 py-2 text-sm",
        rule === r.id && "border-primary bg-primary/5 ring-1 ring-primary",
      )}
    >
      <input
        type="radio"
        name="report-rule"
        required
        checked={rule === r.id}
        onChange={() => setRule(r.id)}
      />
      <span className="min-w-0 flex-1 break-words">{r.violation_name}</span>
      <span className="shrink-0 whitespace-nowrap font-medium text-muted-foreground">
        −{r.point_deduction} điểm
      </span>
    </label>
  );
  return (
    <form
      className="space-y-4 rounded-xl border bg-card p-5"
      onSubmit={(e) => {
        e.preventDefault();
        if (!picked) return;
        if (customer) {
          if (kind && slot)
            c.mutate({
              store,
              employee,
              date,
              slot,
              kind,
              found_by: customer,
              note: text.trim(),
            });
          return;
        }
        m.mutate({
          store_id: store,
          employee_id: employee,
          violation_rule_id: rule,
          incident_date: date,
          // The record always says what happened, also when nothing was typed.
          description: text.trim() || picked.violation_name,
        });
      }}
    >
      <h2 className="font-semibold">Lập biên bản</h2>
      <div className="space-y-1">
        <Label htmlFor="report-employee">Ai vi phạm?</Label>
        <select
          id="report-employee"
          className="h-11 w-full rounded-md border bg-background px-3 text-base sm:text-sm"
          value={employee}
          onChange={(e) => setEmployee(e.target.value)}
          required
        >
          <option value="">Chọn nhân viên</option>
          {employees
            .filter((v) => v.store_id === store && (!reportable || reportable.includes(v.id)))
            .map((v) => (
              <option key={v.id} value={v.id}>
                {v.full_name}
              </option>
            ))}
        </select>
      </div>
      <fieldset className="space-y-3">
        <legend className="mb-1 text-sm font-medium">Lỗi gì?</legend>
        {groups.map((g) => (
          <div key={g.name} className="space-y-1.5">
            <p className="text-xs font-semibold text-muted-foreground">{g.name}</p>
            {g.items.map(choice)}
            {customer && g.items.some((r) => r.id === rule) && (
              <div className="space-y-3 rounded-lg bg-muted p-3">
                <fieldset>
                  <legend className="mb-1.5 text-sm font-medium">Sai chuyện gì?</legend>
                  <div className="flex flex-wrap gap-2">
                    {chips("report-kind", MISTAKES, kind, setKind)}
                  </div>
                </fieldset>
                <fieldset>
                  <legend className="mb-1.5 text-sm font-medium">Ca nào?</legend>
                  <div className="grid grid-cols-3 gap-2">
                    {chips("report-slot", SHIFT, slot, setSlot)}
                  </div>
                </fieldset>
                <p className="text-xs text-muted-foreground">
                  Bạn ấy đã tự nhắn nhóm Zalo để ship bù cho khách thì không lập biên bản.
                </p>
              </div>
            )}
          </div>
        ))}
        <div className="space-y-1.5">
          <p className="text-xs font-semibold text-muted-foreground">Ghi ở chỗ khác</p>
          <Link
            to="/lich-lam"
            search={{ tab: "cham-cong" }}
            className="flex min-h-11 items-center justify-between gap-3 rounded-lg border border-dashed px-3 py-2 text-sm"
          >
            Đi muộn, về sớm, bỏ ca
            <span className="shrink-0 font-medium text-primary">Duyệt công ›</span>
          </Link>
          {!!attendance.length && (
            <details className="text-sm">
              <summary className="cursor-pointer py-2 text-muted-foreground">
                Không ghi được ở Duyệt công? Chọn lỗi giờ giấc ở đây
              </summary>
              <div className="space-y-1.5">{attendance.map(choice)}</div>
            </details>
          )}
        </div>
      </fieldset>
      <div className="space-y-1">
        <Label htmlFor="incident">Ngày xảy ra</Label>
        <Input
          id="incident"
          type="date"
          className="h-11"
          required
          max={today}
          value={date}
          onChange={(e) => setDate(e.target.value)}
        />
      </div>
      <div className="space-y-1">
        <Label htmlFor="report-text">Kể thêm (không bắt buộc)</Label>
        <Textarea
          id="report-text"
          value={text}
          maxLength={customer ? 1000 : 4000}
          placeholder={
            customer
              ? "Ví dụ: thiếu trân châu, khách đánh giá 1 sao"
              : "Ví dụ: đã nhắc 2 lần trong ca"
          }
          onChange={(e) => setText(e.target.value)}
        />
        <p className="text-xs text-muted-foreground">
          Muốn thêm ảnh: lưu biên bản trước, rồi thêm ảnh ở phần chi tiết.
        </p>
      </div>
      {person && picked && (
        <p className="rounded-lg border border-amber-300 bg-amber-50 p-3 text-sm dark:border-amber-800 dark:bg-amber-950/40">
          <b>{person.full_name}</b> · {picked.violation_name}: sẽ bị trừ{" "}
          <b>{picked.point_deduction} điểm</b>
          {customer && " và mất thưởng của ca đó"}
          {customer && can(access, "violations.approve", store)
            ? " ngay khi lưu."
            : " khi biên bản được duyệt."}
        </p>
      )}
      {(m.error || c.error) && <p role="alert">{m.error || c.error}</p>}
      <Button className="h-11 w-full sm:w-auto" disabled={pending}>
        Lưu biên bản
      </Button>
    </form>
  );
}
