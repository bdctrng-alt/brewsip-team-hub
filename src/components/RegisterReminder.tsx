import { useQueries } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useNavigate } from "@tanstack/react-router";
import { CalendarPlus } from "lucide-react";
import { getScheduleWeek } from "@/lib/schedule.functions";
import {
  formatDeadline,
  isRegisterReminderDay,
  needsRegistration,
  nextWeekOf,
  weekLabel,
} from "@/lib/schedule";
import { useAuth } from "@/components/AuthProvider";
import { useStore } from "@/components/StoreContext";
import { Button } from "@/components/ui/button";

/**
 * Owner 2026-12-24: every Friday (the last day to register) staff are told on Tổng quan to
 * register next week's shifts. One button per store they have not registered at yet; the notice
 * goes away once they have.
 */
export function RegisterReminder({ today }: { today: string }) {
  const { access } = useAuth();
  const { setStore } = useStore();
  const navigate = useNavigate();
  const fetch = useServerFn(getScheduleWeek);
  const week = nextWeekOf(today);
  const stores = (access?.stores ?? []).filter((s) => s.is_active);
  const weeks = useQueries({
    queries: stores.map((s) => ({
      queryKey: ["v1-schedule", access?.userId, s.id, week],
      queryFn: () => fetch({ data: { store: s.id, week } }),
      enabled: isRegisterReminderDay(today),
      retry: false,
    })),
  });
  const todo = stores.flatMap((s, i) => {
    const d = weeks[i]?.data;
    return d && needsRegistration(d) ? [{ ...s, deadline: d.deadline }] : [];
  });
  if (!isRegisterReminderDay(today) || !todo.length) return null;
  return (
    <section
      role="alert"
      aria-label="Nhắc đăng ký ca tuần sau"
      className="mb-5 rounded-xl border border-amber-400 bg-amber-50 p-4 text-sm text-amber-950"
    >
      <h2 className="mb-1 flex items-center gap-2 font-semibold">
        <CalendarPlus className="size-4" /> Bạn chưa đăng ký ca tuần sau ({weekLabel(week)})
      </h2>
      <p className="mb-3">
        Hạn đăng ký: <b>{formatDeadline(todo[0]!.deadline)}</b>. Quá hạn thì phải nhờ Quản lý sửa
        giúp.
      </p>
      <div className="flex flex-wrap gap-2">
        {todo.map((s) => (
          <Button
            key={s.id}
            onClick={() => {
              setStore(s.id);
              void navigate({ href: "/lich-lam?tab=dang-ky" });
            }}
          >
            Đăng ký ca{stores.length > 1 ? ` ở ${s.store_name}` : ""}
          </Button>
        ))}
      </div>
    </section>
  );
}
