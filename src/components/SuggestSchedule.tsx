import { useMemo, useState } from "react";
import { ChevronDown, ChevronUp, Sparkles } from "lucide-react";
import { Button } from "@/components/ui/button";
import { useSchedulePlan } from "@/components/useSchedulePlan";
import { gridDayLabel, hourLabel, pickKey, weekDays, type ScheduleWeek } from "@/lib/schedule";
import { dayGaps, monthHours, suggestWeek, whoToAsk, workingSpans, type Gap } from "@/lib/staffing";

// Owner 2026-12-25: one button and one line above the grid, details only when tapped. The button
// adds unsaved ticks from the registrations; the manager changes them freely and saves.

const gapTime = (g: Gap) => `${gridDayLabel(g.date)} ${hourLabel(g.start)} đến ${hourLabel(g.end)}`;
const hoursText = (h: number) => `${h.toLocaleString("vi-VN", { maximumFractionDigits: 1 })} giờ`;

export function SuggestSchedule({
  d,
  store,
  today,
  picks,
  suggested,
  refused,
  stale,
  onSuggest,
  onUndo,
  onNeeds,
}: {
  d: ScheduleWeek;
  store: string;
  today: string;
  picks: Set<string>;
  /** Ticks the app added that are still there and not saved. */
  suggested: Set<string>;
  /** Suggestions the manager took away: not proposed again. */
  refused: Set<string>;
  /** The manager changed something after the last suggestion. */
  stale: boolean;
  /** The new suggestions, in place of the earlier ones. */
  onSuggest: (keys: string[]) => void;
  onUndo: () => void;
  onNeeds: () => void;
}) {
  const plan = useSchedulePlan(store, d.week_start);
  const [open, setOpen] = useState(false);
  const [nothing, setNothing] = useState(false);
  const p = plan.data;
  const days = weekDays(d.week_start);
  const gaps = useMemo(() => {
    if (!p) return [];
    const spans = workingSpans(d, picks);
    return weekDays(d.week_start)
      .filter((day) => day >= today)
      .flatMap((day) =>
        dayGaps(
          day,
          p.needs,
          spans.filter((s) => s.date === day),
        ),
      );
  }, [d, p, picks, today]);

  if (plan.error)
    return (
      <p role="alert" className="text-sm text-red-700">
        {plan.error.message}
      </p>
    );
  if (!p || days[6]! <= today) return null;
  if (p.needs.length === 0)
    return (
      <div className="flex flex-wrap items-center gap-3 rounded-xl border bg-card p-3 text-sm">
        <span>Muốn app gợi ý lịch thì khai số người cần theo giờ trước.</span>
        <Button size="sm" variant="outline" onClick={onNeeds}>
          Khai số người cần
        </Button>
      </div>
    );

  const short = gaps.filter((g) => g.have < g.min);
  const light = gaps.filter((g) => g.have >= g.min);
  const name = new Map(d.employees.map((e) => [e.id, e.name]));
  const works = new Set(d.registrations.map((r) => r.employee_id));
  const months = [...new Set(days.map((x) => x.slice(0, 7)))];
  const suggest = () => {
    // Earlier suggestions are worked out again around what the manager chose.
    const own = new Set([...picks].filter((k) => !suggested.has(k)));
    const more = suggestWeek(d, p, own, today, refused).map(pickKey);
    setNothing(more.length === 0);
    onSuggest(more);
  };

  return (
    <div className="space-y-2 rounded-xl border bg-card p-3 text-sm">
      <div className="flex flex-wrap items-center gap-2">
        <Button size="sm" onClick={suggest}>
          <Sparkles className="size-4" /> {suggested.size > 0 ? "Gợi ý lại" : "Gợi ý lịch"}
        </Button>
        {suggested.size > 0 && (
          <Button size="sm" variant="outline" onClick={onUndo}>
            Bỏ gợi ý
          </Button>
        )}
        <button
          type="button"
          aria-expanded={open}
          className="inline-flex min-h-9 items-center gap-1 text-left underline-offset-4 hover:underline"
          onClick={() => setOpen(!open)}
        >
          {short.length > 0 ? (
            <b className="text-red-700">
              Thiếu người {short.length} chỗ: {short.slice(0, 2).map(gapTime).join(", ")}
              {short.length > 2 && "…"}
            </b>
          ) : light.length > 0 ? (
            <span>Đủ mức ít nhất, {light.length} chỗ chưa được số muốn có</span>
          ) : (
            <span className="text-green-700">Đủ người cả tuần</span>
          )}
          {open ? (
            <ChevronUp className="size-4 shrink-0" />
          ) : (
            <ChevronDown className="size-4 shrink-0" />
          )}
        </button>
      </div>
      {stale && suggested.size > 0 && (
        <p className="font-medium text-fuchsia-800">
          Bạn vừa đổi lịch. Bấm Gợi ý lại thì app giữ nguyên ca bạn chọn và tính lại các ca gợi ý.
        </p>
      )}
      {(nothing || suggested.size > 0) && (
        <p role="status" className="text-muted-foreground">
          {nothing
            ? "Không gợi ý thêm được ca nào: đã đủ người, hoặc không còn ai đăng ký giờ đang thiếu."
            : `${suggested.size} ca có chữ “Gợi ý” là app xếp, chưa lưu. Sửa lại tùy ý rồi bấm Lưu lịch. Ngày lễ, ngày đông thì tự xếp thêm người.`}
        </p>
      )}
      {open && (
        <div className="grid gap-4 border-t pt-3 md:grid-cols-2">
          <div className="space-y-2">
            {[...short, ...light].map((g) => {
              const ask = whoToAsk(d, p, picks, g).slice(0, 3);
              return (
                <div key={`${g.date}${g.start}`}>
                  <div className={g.have < g.min ? "font-medium text-red-700" : ""}>
                    {gapTime(g)}: có {g.have} người, {g.have < g.min ? "ít nhất" : "muốn có"}{" "}
                    {g.have < g.min ? g.min : g.want}
                  </div>
                  <div className="text-muted-foreground">
                    {ask.length === 0
                      ? "Không còn ai trống giờ này."
                      : `Hỏi thử: ${ask
                          .map(
                            (a) =>
                              `${name.get(a.employee_id)} (${a.registered ? "có đăng ký" : "chưa đăng ký"}, ${hoursText(a.hours)})`,
                          )
                          .join(", ")}`}
                  </div>
                </div>
              );
            })}
            {gaps.length === 0 && <p>Giờ nào cũng đủ số người muốn có.</p>}
          </div>
          <div className="space-y-3">
            {months.map((m) => {
              const hours = monthHours(d, p, picks, m);
              return (
                <div key={m}>
                  <div className="font-medium">
                    Giờ làm tháng {Number(m.slice(5))}, tính cả lịch này
                  </div>
                  <ul className="mt-1 grid gap-x-4 sm:grid-cols-2">
                    {d.employees
                      .map((e) => ({ e, h: hours.get(e.id) ?? 0 }))
                      .sort((a, b) => b.h - a.h)
                      .filter(({ e, h }) => h > 0 || works.has(e.id))
                      .map(({ e, h }) => (
                        <li key={e.id} className="flex justify-between gap-2">
                          <span className="min-w-0 truncate">{e.name}</span>
                          <span className="shrink-0 tabular-nums">{hoursText(h)}</span>
                        </li>
                      ))}
                  </ul>
                </div>
              );
            })}
          </div>
        </div>
      )}
    </div>
  );
}
