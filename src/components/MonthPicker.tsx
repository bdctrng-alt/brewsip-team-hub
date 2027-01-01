import { ChevronLeft, ChevronRight } from "lucide-react";
import { Button } from "@/components/ui/button";
import { localDate } from "@/lib/performance";
import { monthChoices, shiftMonth } from "@/lib/period";

/**
 * Pick a month. Not <input type="month">: Safari on a Mac and Firefox show that as a plain text box,
 * where changing one character jumps back to this month (Owner 2027-01-01).
 */
export function MonthPicker({
  value,
  onChange,
  label = "Tháng",
  id,
  max,
}: {
  value: string;
  onChange: (month: string) => void;
  label?: string;
  id?: string;
  max?: string;
}) {
  return (
    <div className="flex items-center gap-1">
      <Button
        type="button"
        variant="outline"
        size="icon"
        className="size-11 shrink-0"
        aria-label="Tháng trước"
        title="Tháng trước"
        onClick={() => onChange(shiftMonth(value, -1))}
      >
        <ChevronLeft aria-hidden />
      </Button>
      <select
        id={id}
        aria-label={label}
        className="h-11 min-w-0 rounded-md border border-input bg-background px-3 text-base md:text-sm"
        value={value}
        onChange={(e) => onChange(e.target.value)}
      >
        {monthChoices(value, localDate().slice(0, 7), max).map((m) => (
          <option key={m} value={m}>
            Tháng {m.split("-").reverse().join("/")}
          </option>
        ))}
      </select>
      <Button
        type="button"
        variant="outline"
        size="icon"
        className="size-11 shrink-0"
        aria-label="Tháng sau"
        title="Tháng sau"
        disabled={!!max && value >= max}
        onClick={() => onChange(shiftMonth(value, 1))}
      >
        <ChevronRight aria-hidden />
      </Button>
    </div>
  );
}
