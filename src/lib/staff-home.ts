import type { AttendanceRecord } from "./attendance";
import { hm } from "./attendance";
import type { MyShift } from "./schedule";

export type TodayLine = {
  key: string;
  title: string;
  store: string;
  text: string;
  tone: "todo" | "working" | "done" | "leave";
};

/**
 * "Ca hôm nay" on the staff home: one line per scheduled shift with its Vào ca / Ra ca state, then
 * punches outside the schedule. `now` is Hà Nội time as "HH:MM".
 */
export function todayLines(
  shifts: MyShift[],
  records: AttendanceRecord[],
  now: string,
): TodayLine[] {
  const own = new Set(shifts.map((s) => s.id));
  return [
    ...shifts.map((s): TodayLine => {
      const r = records.find((x) => x.assignment_id === s.id);
      const base = { key: s.id, title: `${s.shift_name} ${s.start}–${s.end}`, store: s.store_name };
      if (!r?.check_in) {
        if (s.leave_reason) return { ...base, text: "Nghỉ phép", tone: "leave" };
        return {
          ...base,
          text: now >= s.end ? "Hết ca, không có giờ Vào ca" : "Chưa Vào ca",
          tone: "todo",
        };
      }
      return { ...base, ...punched(r, now >= s.end) };
    }),
    ...records
      .filter((r) => r.check_in && !(r.assignment_id && own.has(r.assignment_id)))
      .map((r): TodayLine => ({
        key: r.id,
        title: r.shift_name ? `${r.shift_name} ${r.start}–${r.end}` : "Ngoài lịch",
        store: "",
        ...punched(r, false),
      })),
  ];
}

function punched(r: AttendanceRecord, over: boolean): Pick<TodayLine, "text" | "tone"> {
  if (r.check_out)
    return { text: `Đã Vào ca ${hm(r.check_in)} · Ra ca ${hm(r.check_out)}`, tone: "done" };
  return {
    text: `Đã Vào ca ${hm(r.check_in)}${over ? " · hết giờ ca, nhớ Ra ca" : ""}`,
    tone: "working",
  };
}

/** What to do at the counter next; null when nothing is left to punch today. */
export function nextPunch(lines: TodayLine[], shifts: MyShift[], now: string) {
  if (lines.some((l) => l.tone === "working")) return "Ra ca";
  const left = shifts.some(
    (s) => now < s.end && lines.some((l) => l.key === s.id && l.tone === "todo"),
  );
  return left ? "Vào ca" : null;
}
