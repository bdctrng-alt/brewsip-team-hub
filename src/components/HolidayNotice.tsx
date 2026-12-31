import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { getHolidayDays } from "@/lib/payroll.functions";
import { holidayLines, timesText } from "@/lib/payroll";
import { localDate } from "@/lib/performance";
import { addDays } from "@/lib/schedule";
import { useAuth } from "@/components/AuthProvider";

// Under "v1-payroll", so saving or removing a holiday on Bảng lương refreshes it.
function useHolidayDays(from: string, to: string) {
  const { access } = useAuth();
  const fetch = useServerFn(getHolidayDays);
  return useQuery({
    queryKey: ["v1-payroll", "holiday-days", access?.userId, from, to],
    queryFn: () => fetch({ data: { from, to } }),
    enabled: !!access,
    retry: false,
  }).data;
}

/**
 * Owner 2026-12-31: staff see the days with holiday pay (SQL 113), on Tổng quan (today and the next
 * 14 days, all their stores) and on Lịch làm (the week and store shown). Nothing when there is none
 * or when it cannot be loaded.
 */
export function HolidayNotice({ from, to, store }: { from?: string; to?: string; store?: string }) {
  const { access } = useAuth();
  const today = localDate();
  const all = useHolidayDays(from ?? today, to ?? addDays(today, 14)) ?? [];
  const list = store ? all.filter((h) => h.store_id === store) : all;
  if (!list.length) return null;
  const many = (access?.stores.length ?? 0) > 1 || new Set(list.map((h) => h.store_id)).size > 1;
  return (
    <section
      aria-label="Lương ngày lễ"
      className="mb-4 rounded-xl border border-green-400 bg-green-50 p-4 text-green-950"
    >
      {holidayLines(list, today, !store && many).map((x) => (
        <p key={x} className="font-semibold">
          {x}
        </p>
      ))}
    </section>
  );
}

/** Day → multiplier, for the day headers of the week grids. */
export function useHolidayMarks(week: string, store: string) {
  const list = useHolidayDays(week, addDays(week, 6)) ?? [];
  return new Map(list.filter((h) => h.store_id === store).map((h) => [h.day, h.multiplier]));
}
export function HolidayMark({ times }: { times: number | undefined }) {
  if (!times) return null;
  return (
    <span className="mx-auto mt-0.5 block w-fit rounded bg-green-100 px-1.5 text-[11px] font-semibold text-green-900">
      lương x{timesText(times)}
    </span>
  );
}
