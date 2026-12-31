import { CalendarDays, ChevronLeft, ChevronRight } from "lucide-react";
import { Button } from "./ui/button";
import { addDays, dayLabel, shortDate } from "@/lib/schedule";

/** One day at a time with the arrows; the day in the middle opens the calendar. */
export function DayNav({
  date,
  today,
  future = false,
  onDate,
}: {
  date: string;
  today: string;
  /** Also the days to come. */
  future?: boolean;
  onDate: (d: string) => void;
}) {
  const near = date === today ? "Hôm nay" : date === addDays(today, -1) ? "Hôm qua" : "";
  return (
    <div role="group" aria-label="Xem ngày">
      <div className="flex items-center gap-2">
        <Button
          variant="outline"
          className="size-12 shrink-0 px-0"
          aria-label="Ngày trước"
          onClick={() => onDate(addDays(date, -1))}
        >
          <ChevronLeft />
        </Button>
        <label className="relative flex h-12 min-w-0 flex-1 items-center justify-center gap-2 rounded-md border bg-card focus-within:ring-2 focus-within:ring-ring">
          <CalendarDays aria-hidden className="size-4 shrink-0 text-muted-foreground" />
          <span className="truncate">
            {near && <b>{near}, </b>}
            {near ? shortDate(date) : dayLabel(date)}
          </span>
          <input
            type="date"
            aria-label="Chọn ngày"
            className="absolute inset-0 size-full cursor-pointer opacity-0"
            value={date}
            max={future ? undefined : today}
            onClick={(e) => {
              try {
                e.currentTarget.showPicker();
              } catch {
                // Older browsers open it by themselves.
              }
            }}
            onChange={(e) => e.target.value && onDate(e.target.value)}
          />
        </label>
        <Button
          variant="outline"
          className="size-12 shrink-0 px-0"
          aria-label="Ngày sau"
          disabled={!future && date >= today}
          onClick={() => onDate(addDays(date, 1))}
        >
          <ChevronRight />
        </Button>
      </div>
      {/* Under the row, as a way back: beside the day it read as a second date (Owner 2026-12-29). */}
      {date !== today && (
        <Button variant="link" className="h-11 w-full" onClick={() => onDate(today)}>
          Quay về hôm nay
        </Button>
      )}
    </div>
  );
}
