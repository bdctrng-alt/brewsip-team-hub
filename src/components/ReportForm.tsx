import { useState } from "react";
import { Link } from "@tanstack/react-router";
import { useServerFn } from "@tanstack/react-start";
import { can } from "@/lib/access";
import { type Slot } from "@/lib/checklist";
import { MISTAKES, type MistakeInput, type MistakeKind } from "@/lib/customer-mistake";
import { saveMistake } from "@/lib/customer-mistake.functions";
import { formatDay } from "@/lib/employee-labels";
import { createViolation } from "@/lib/performance.functions";
import { localDate, reportGroups, type Rule } from "@/lib/performance";
import { dots, vnd } from "@/lib/revenue";
import { SHIP_CAP, SHIP_FROM, shipCut, type ShipFeeInput } from "@/lib/ship-fee";
import { saveShipFee } from "@/lib/ship-fee.functions";
import { cn } from "@/lib/utils";
import { useAuth } from "./AuthProvider";
import { usePerformanceWrite } from "./PerformanceUI";
import { useSave } from "./useSave";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { Label } from "./ui/label";
import { Textarea } from "./ui/textarea";

/** Picked instead of a fault: the person owned up and the item was shipped to the customer (SQL 114). */
const SHIP = "ship";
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
  const shipping = rule === SHIP;
  const [fee, setFee] = useState("");
  const cost = Number(fee.replace(/\D/g, ""));
  const shipFn = useServerFn(saveShipFee);
  const s = useSave(
    (data: ShipFeeInput) => shipFn({ data }),
    ["v1-ship-fees", "v1-bonus"],
    () => onSaved(),
  );
  const pending = m.isPending || c.isPending || s.pending;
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
  // Quản lý and up only: it changes somebody's bonus at once.
  const canShip = can(access, "violations.approve", store);
  const shipGroup = groups.find((g) => g.items.some((r) => r.customer_fault));
  const shipChoice = (
    <>
      <label
        className={cn(
          "flex min-h-11 cursor-pointer items-center gap-3 rounded-lg border px-3 py-2 text-sm",
          shipping && "border-primary bg-primary/5 ring-1 ring-primary",
        )}
      >
        <input
          type="radio"
          name="report-rule"
          required
          checked={shipping}
          onChange={() => setRule(SHIP)}
        />
        <span className="min-w-0 flex-1 break-words">Tự báo và ship bù cho khách</span>
        <span className="shrink-0 whitespace-nowrap font-medium text-muted-foreground">
          Không trừ điểm
        </span>
      </label>
      {shipping && (
        <div className="space-y-1 rounded-lg bg-muted p-3">
          <Label htmlFor="report-ship">Tiền ship hết bao nhiêu?</Label>
          <Input
            id="report-ship"
            className="h-11 bg-background"
            inputMode="numeric"
            required
            maxLength={9}
            placeholder="Ví dụ: 18.000"
            value={fee}
            onChange={(e) => setFee(dots(e.target.value))}
          />
          <p className="text-xs text-muted-foreground">
            Giảm thưởng tháng đúng bằng tiền ship, tối đa {vnd(SHIP_CAP)} một lần. Không trừ vào
            lương. Tính từ {formatDay(SHIP_FROM)}.
          </p>
        </div>
      )}
    </>
  );
  return (
    <form
      className="space-y-4 rounded-xl border bg-card p-5"
      onSubmit={(e) => {
        e.preventDefault();
        if (shipping) {
          s.run({ store, employee, date, fee: cost, note: text.trim() });
          return;
        }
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
                  Bạn ấy đã tự nhắn nhóm để ship bù cho khách thì không lập biên bản
                  {canShip ? ", chọn “Tự báo và ship bù cho khách”." : "."}
                </p>
              </div>
            )}
            {canShip && g === shipGroup && shipChoice}
          </div>
        ))}
        {canShip && !shipGroup && shipChoice}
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
          maxLength={customer || shipping ? 1000 : 4000}
          placeholder={
            customer || shipping
              ? "Ví dụ: thiếu trân châu, khách đánh giá 1 sao"
              : "Ví dụ: đã nhắc 2 lần trong ca"
          }
          onChange={(e) => setText(e.target.value)}
        />
        {!shipping && (
          <p className="text-xs text-muted-foreground">
            Muốn thêm ảnh: lưu biên bản trước, rồi thêm ảnh ở phần chi tiết.
          </p>
        )}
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
      {person && shipping && cost > 0 && (
        <p className="rounded-lg border border-amber-300 bg-amber-50 p-3 text-sm dark:border-amber-800 dark:bg-amber-950/40">
          <b>{person.full_name}</b>: thưởng tháng giảm <b>{vnd(shipCut(cost))}</b>
          {cost > SHIP_CAP && `, quán chịu ${vnd(cost - SHIP_CAP)}`}. Không trừ điểm, vẫn giữ thưởng
          ca.
        </p>
      )}
      {(m.error || c.error || s.error) && <p role="alert">{m.error || c.error || s.error}</p>}
      <Button className="h-11 w-full sm:w-auto" disabled={pending}>
        {shipping ? "Lưu tiền ship" : "Lưu biên bản"}
      </Button>
    </form>
  );
}
