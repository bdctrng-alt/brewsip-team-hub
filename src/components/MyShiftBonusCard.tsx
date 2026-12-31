import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { PartyPopper } from "lucide-react";
import { getMyRevenueWaiting, getMyShiftBonus } from "@/lib/shift-revenue.functions";
import { vnd } from "@/lib/revenue";
import { localDate } from "@/lib/performance";
import { useAuth } from "@/components/AuthProvider";

/**
 * Owner 2026-12-28: the shift bonus is paid with the month's pay, but the people on a shift that
 * reached its target see it the same day, with what they have so far this month.
 */
export function MyShiftBonusCard() {
  const { access } = useAuth();
  const today = localDate();
  const month = today.slice(0, 7);
  const fetch = useServerFn(getMyShiftBonus);
  const q = useQuery({
    queryKey: ["v1-my-shift-bonus", access?.userId, month],
    queryFn: () => fetch({ data: { month } }),
    enabled: !!access,
    retry: false,
  });
  const rows = (q.data ?? []).filter((r) => r.total > 0);
  const waitFn = useServerFn(getMyRevenueWaiting);
  const waiting =
    useQuery({
      queryKey: ["v1-my-revenue-waiting", access?.userId, month],
      queryFn: () => waitFn({ data: { month } }),
      // Shift bonus counts from 01/2027.
      enabled: !!access && month >= "2027-01",
      retry: false,
    }).data ?? 0;
  if (!rows.length && !waiting) return null;
  const yesterday = new Date(`${today}T00:00:00Z`);
  yesterday.setUTCDate(yesterday.getUTCDate() - 1);
  const recent = new Set([today, yesterday.toISOString().slice(0, 10)]);
  const [y, m] = month.split("-");
  return (
    <section
      className="mb-4 rounded-xl border border-green-300 bg-green-50 p-4"
      aria-label="Thưởng ca của bạn"
    >
      {rows.map((r) => {
        const fresh = r.awards.filter((a) => recent.has(a.date));
        return (
          <div key={r.store_id} className="space-y-1">
            {fresh.map((a) => (
              <p key={`${a.date}-${a.shift}`} className="flex items-center gap-2 font-semibold">
                <PartyPopper className="size-5 text-green-700" />
                {a.shift} {a.date === today ? "hôm nay" : "hôm qua"} đạt doanh thu, bạn được +
                {vnd(a.amount)}
              </p>
            ))}
            <p className="text-sm">
              Thưởng ca tháng {Number(m)}/{y}
              {rows.length > 1 ? ` (${r.store_name})` : ""}: <b>{vnd(r.total)}</b> ·{" "}
              {r.awards.length} ca đạt. Cộng vào lương cuối tháng.
            </p>
          </div>
        );
      })}
      {waiting > 0 && (
        <p className="text-sm">
          {waiting} ca bạn làm đang chờ duyệt doanh thu. Duyệt xong, ca nào đạt mới cộng thưởng.
        </p>
      )}
    </section>
  );
}
