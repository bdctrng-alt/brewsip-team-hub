import { useState } from "react";
import { Link } from "@tanstack/react-router";
import { useServerFn } from "@tanstack/react-start";
import { createViolation } from "@/lib/performance.functions";
import { localDate, reportGroups, type Rule } from "@/lib/performance";
import { cn } from "@/lib/utils";
import { usePerformanceWrite } from "./PerformanceUI";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { Label } from "./ui/label";
import { Textarea } from "./ui/textarea";

/** "Lập biên bản": pick the person, tap the fault, save. The day is today and the story is optional. */
export function ReportForm({
  store,
  rules,
  employees,
  reportable,
  onSaved,
  onCustomerMistake,
}: {
  store: string;
  rules: Rule[];
  employees: { id: string; store_id: string; full_name: string }[];
  /** Cấp dưới không lập biên bản cho cấp trên: only these ids are offered (null = no filter). */
  reportable?: string[] | null;
  onSaved: (id: string) => void;
  /** Wrong or missing items for a customer are written in the tab "Lỗi với khách". */
  onCustomerMistake: () => void;
}) {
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
          </div>
        ))}
        <div className="space-y-1.5">
          <p className="text-xs font-semibold text-muted-foreground">Ghi ở chỗ khác</p>
          <button
            type="button"
            className="flex min-h-11 w-full items-center justify-between gap-3 rounded-lg border border-dashed px-3 py-2 text-left text-sm"
            onClick={onCustomerMistake}
          >
            Làm sai, làm thiếu đồ cho khách
            <span className="shrink-0 font-medium text-primary">Lỗi với khách ›</span>
          </button>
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
          maxLength={4000}
          placeholder="Ví dụ: đã nhắc 2 lần trong ca"
          onChange={(e) => setText(e.target.value)}
        />
        <p className="text-xs text-muted-foreground">
          Muốn thêm ảnh: lưu biên bản trước, rồi thêm ảnh ở phần chi tiết.
        </p>
      </div>
      {person && picked && (
        <p className="rounded-lg border border-amber-300 bg-amber-50 p-3 text-sm dark:border-amber-800 dark:bg-amber-950/40">
          <b>{person.full_name}</b> · {picked.violation_name}: sẽ bị trừ{" "}
          <b>{picked.point_deduction} điểm</b> khi biên bản được duyệt.
        </p>
      )}
      {m.error && <p role="alert">{m.error}</p>}
      <Button className="h-11 w-full sm:w-auto" disabled={m.isPending}>
        Lưu biên bản
      </Button>
    </form>
  );
}
