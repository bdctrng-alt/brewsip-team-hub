import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { getSchedulePlan } from "@/lib/schedule.functions";
import { useAuth } from "@/components/AuthProvider";

/** Số người cần and everybody's hours this month (SQL 79), for Quản lý trở lên. */
export function useSchedulePlan(store: string, week: string) {
  const { access } = useAuth();
  const load = useServerFn(getSchedulePlan);
  return useQuery({
    queryKey: ["v1-schedule-plan", access?.userId, store, week],
    queryFn: () => load({ data: { store, week } }),
    enabled: !!access,
    retry: false,
  });
}
