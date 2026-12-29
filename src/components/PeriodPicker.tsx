import { useState } from "react";
import { PERIODS, periodOf, periodRange, type Period, type Range } from "@/lib/period";
import { Button } from "./ui/button";
import { Input } from "./ui/input";

/** Which days a list shows; no days = everything. */
export function PeriodPicker({
  value,
  today,
  onChange,
  quick = false,
}: {
  value: Range;
  today: string;
  onChange: (r: Range) => void;
  /** Only Hôm nay, Tuần này, Tháng này, Tháng trước. */
  quick?: boolean;
}) {
  const none = !value.from && !value.to;
  const now = none ? undefined : periodOf(value, today);
  const [picking, setPicking] = useState(false);
  const own = !quick && (picking || (!none && !now));
  const pick = (r: Range) => {
    setPicking(false);
    onChange(r);
  };
  const chip = (text: string, on: boolean, onClick: () => void) => (
    <Button
      key={text}
      size="sm"
      variant={on ? "default" : "outline"}
      className="h-11 px-1"
      aria-pressed={on}
      onClick={onClick}
    >
      {text}
    </Button>
  );
  return (
    <div role="group" aria-label="Thời gian" className="max-w-2xl space-y-2">
      <div
        className={`grid gap-2 ${quick ? "grid-cols-2 sm:grid-cols-4" : "grid-cols-3 sm:grid-cols-6"}`}
      >
        {!quick && chip("Tất cả", none && !own, () => pick({ from: "", to: "" }))}
        {(Object.keys(PERIODS) as Period[]).map((p) =>
          chip(PERIODS[p], now === p && !own, () => pick(periodRange(p, today))),
        )}
        {!quick && chip("Chọn ngày", own, () => setPicking(true))}
      </div>
      {own && (
        <div className="grid grid-cols-2 gap-2">
          {(["from", "to"] as const).map((k) => (
            <label key={k} className="min-w-0 text-xs text-muted-foreground">
              {k === "from" ? "Từ ngày" : "Đến ngày"}
              <Input
                type="date"
                className="h-11 min-w-0 text-foreground"
                value={value[k]}
                onChange={(e) => {
                  // Stays open while the second day is still to be picked.
                  setPicking(true);
                  onChange({ ...value, [k]: e.target.value });
                }}
              />
            </label>
          ))}
        </div>
      )}
    </div>
  );
}
