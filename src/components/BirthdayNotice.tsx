import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { birthdayNames } from "@/lib/birthdays";
import { getBirthdaysToday } from "@/lib/birthdays.functions";
import { localDate } from "@/lib/performance";
import { useAuth } from "@/components/AuthProvider";

/**
 * Owner 2026-12-25: on somebody's birthday everybody sees it on Tổng quan, whatever their role or
 * store. Name and store only: no age and nothing about the birthday bonus. Nothing is shown on
 * other days, nor when it cannot be loaded (a greeting is not worth an error box).
 */
export function BirthdayNotice() {
  const { access } = useAuth();
  const fetch = useServerFn(getBirthdaysToday);
  const q = useQuery({
    queryKey: ["v1-birthdays", access?.userId, localDate()],
    queryFn: () => fetch(),
    enabled: !!access,
    retry: false,
  });
  const people = q.data ?? [];
  if (!people.length) return null;
  const others = people.filter((p) => !p.is_me);
  const mine = others.length < people.length;
  return (
    <section
      aria-label="Sinh nhật hôm nay"
      className="mb-5 space-y-1 rounded-xl border border-pink-300 bg-pink-50 p-4 text-sm text-pink-950"
    >
      {mine && <h2 className="text-base font-semibold">Chúc mừng sinh nhật bạn!</h2>}
      {others.length > 0 && (
        <p>
          Hôm nay {mine ? "cũng " : ""}là sinh nhật của <b>{birthdayNames(others)}</b>. Mọi người
          cùng chúc mừng nhé!
        </p>
      )}
    </section>
  );
}
