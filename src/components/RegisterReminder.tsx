import { useQueries } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useNavigate } from "@tanstack/react-router";
import { CalendarPlus } from "lucide-react";
import { getScheduleWeek } from "@/lib/schedule.functions";
import {
  formatDeadline,
  isRegisterReminderDay,
  missPoints,
  needsRegistration,
  nextWeekOf,
  weekLabel,
} from "@/lib/schedule";
import { isFrontline } from "@/lib/access";
import { useAuth } from "@/components/AuthProvider";
import { useStore } from "@/components/StoreContext";
import { Button } from "@/components/ui/button";

/**
 * Owner 2026-12-24/25: every Thursday and Friday (the last two days to register) Nhân viên and Trưởng ca are told
 * to register next week's shifts, on Tổng quan, Chấm công and Lịch làm. One button per store they
 * have not registered at yet; the notice goes away once they have. `except` leaves out the store
 * whose Đăng ký ca form is already on screen.
 */
export function RegisterReminder({
  today,
  except,
}: {
  today: string;
  except?: string | undefined;
}) {
  const { access } = useAuth();
  const { setStore } = useStore();
  const navigate = useNavigate();
  const fetch = useServerFn(getScheduleWeek);
  const week = nextWeekOf(today);
  const show = isFrontline(access) && isRegisterReminderDay(today);
  const stores = (access?.stores ?? []).filter((s) => s.is_active);
  const weeks = useQueries({
    queries: stores.map((s) => ({
      queryKey: ["v1-schedule", access?.userId, s.id, week],
      queryFn: () => fetch({ data: { store: s.id, week } }),
      enabled: show,
      retry: false,
    })),
  });
  const todo = stores.flatMap((s, i) => {
    const d = weeks[i]?.data;
    return s.id !== except && d && needsRegistration(d)
      ? [{ ...s, deadline: d.deadline, points: missPoints(d, d.my_employee_id) }]
      : [];
  });
  if (!show || !todo.length) return null;
  // Points are only lost by registering nowhere at all (SQL 77).
  const nowhere = weeks.every(
    (w) => !w.data?.registrations.some((r) => r.employee_id === w.data?.my_employee_id),
  );
  const points = nowhere ? todo[0]!.points : 0;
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
        Hạn đăng ký: <b>{formatDeadline(todo[0]!.deadline)}</b>. Quá hạn thì phải báo Quản lý trở
        lên để được xếp ca
        {points > 0 && (
          <>
            {" "}
            và <b>bị trừ {points} điểm</b> nếu không đăng ký ca nào
          </>
        )}
        .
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
