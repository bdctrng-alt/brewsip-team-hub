import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { getAttendanceRange } from "@/lib/attendance.functions";

/** Several days of one store's attendance in a single request (SQL 55), at most 41 days. */
export function useAttendanceDays(store: string, from: string, to: string, enabled = true) {
  const fetchRange = useServerFn(getAttendanceRange);
  return useQuery({
    // Same first key as one day, so every save that refreshes a day refreshes this too.
    queryKey: ["v1-attendance-day", store, from, to],
    queryFn: () => fetchRange({ data: { store, from, to } }),
    enabled: enabled && from <= to,
    retry: false,
    staleTime: 60_000,
  });
}
