import { z } from "zod";
import {
  addDays,
  coveredBy,
  isoWeekday,
  overlaps,
  pickKey,
  shiftHours,
  weekDays,
  type Pick,
  type ScheduleWeek,
} from "./schedule";

// Số người cần & Gợi ý lịch (Owner 2026-12-25, SQL 79). The manager states per hour range how many
// people they want and the least they accept; the suggestion fills the week from what people
// registered and evens out their hours over the month. It is only a proposal: nothing is saved here.

export const DAY_KINDS = ["weekday", "weekend"] as const;
export type DayKind = (typeof DAY_KINDS)[number];
export type StaffingNeed = {
  day_kind: DayKind;
  start: string;
  end: string;
  want: number;
  min: number;
};
export type PlanPerson = {
  employee_id: string;
  start_date: string | null;
  /** Hours per month ("2026-12") outside this week, all stores: worked, plus scheduled days to come. */
  hours: Record<string, number>;
  /** Shifts of this week at another store. */
  busy: { date: string; start: string; end: string }[];
};
export type SchedulePlan = { needs: StaffingNeed[]; people: PlanPerson[] };

const hhmm = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, "Giờ dạng 07:00");
const count = z.number({ message: "Số người phải là số" }).int("Số người phải là số nguyên");
export const needsInput = z.object({
  store: z.uuid(),
  items: z
    .array(
      z
        .object({
          day_kind: z.enum(DAY_KINDS),
          start: hhmm,
          end: hhmm,
          want: count.min(1, "“Muốn có” ít nhất là 1").max(30, "Tối đa 30 người"),
          min: count.min(0, "“Ít nhất” không được âm"),
        })
        .refine((n) => n.end > n.start, "Giờ kết thúc phải sau giờ bắt đầu")
        .refine((n) => n.min <= n.want, "“Ít nhất” không được lớn hơn “muốn có”"),
    )
    .max(40)
    .refine(
      (all) =>
        !all.some((a, i) =>
          all.some((b, j) => j > i && a.day_kind === b.day_kind && overlaps(a, b)),
        ),
      "Có hai khung giờ trùng nhau",
    ),
});

/** Saturday and Sunday use their own numbers when there are any, else those of a weekday. */
export function needsOn(date: string, needs: StaffingNeed[]) {
  const weekend = needs.filter((n) => n.day_kind === "weekend");
  if (isoWeekday(date) >= 6 && weekend.length > 0) return weekend;
  return needs.filter((n) => n.day_kind === "weekday");
}

type Span = { start: string; end: string };
export type Gap = Span & { date: string; have: number; want: number; min: number };

/** Hour ranges of one day with fewer people than wanted, neighbours with the same numbers joined. */
export function dayGaps(date: string, needs: StaffingNeed[], working: Span[]): Gap[] {
  const today = needsOn(date, needs);
  const cuts = [...new Set([...today, ...working].flatMap((s) => [s.start, s.end]))].sort();
  const gaps: Gap[] = [];
  for (let i = 0; i + 1 < cuts.length; i++) {
    const start = cuts[i]!;
    const end = cuts[i + 1]!;
    const need = today.find((n) => n.start <= start && n.end >= end);
    if (!need) continue;
    const have = working.filter((w) => w.start <= start && w.end >= end).length;
    if (have >= need.want) continue;
    const last = gaps[gaps.length - 1];
    if (
      last?.end === start &&
      last.have === have &&
      last.want === need.want &&
      last.min === need.min
    )
      last.end = end;
    else gaps.push({ date, start, end, have, want: need.want, min: need.min });
  }
  return gaps;
}

const monthOf = (d: string) => d.slice(0, 7);
const dayNumber = (d: string) => Number(d.slice(8));

/** Shifts by person and day for a set of picks; people on approved leave are not counted. */
export function workingSpans(d: ScheduleWeek, picks: Set<string>) {
  const saved = new Map(d.assignments.map((a) => [pickKey(a), a]));
  const types = new Map(d.shift_types.map((t) => [t.id, t]));
  const out: (Pick & Span)[] = [];
  for (const k of picks) {
    const [employee_id, date, shift_type_id] = k.split("|") as [string, string, string];
    const a = saved.get(k);
    if (a?.leave_reason) continue;
    const t = a ?? types.get(shift_type_id);
    if (t) out.push({ employee_id, date, shift_type_id, start: t.start, end: t.end });
  }
  return out;
}

/** Hours of each person in one month, this week's picks included. */
export function monthHours(
  d: ScheduleWeek,
  plan: SchedulePlan,
  picks: Set<string>,
  month: string,
): Map<string, number> {
  const m = new Map<string, number>();
  for (const p of plan.people) {
    const away = p.busy
      .filter((b) => monthOf(b.date) === month)
      .reduce((s, b) => s + shiftHours(b.start, b.end), 0);
    m.set(p.employee_id, (p.hours[month] ?? 0) + away);
  }
  for (const s of workingSpans(d, picks))
    if (monthOf(s.date) === month)
      m.set(s.employee_id, (m.get(s.employee_id) ?? 0) + shiftHours(s.start, s.end));
  return m;
}

export type AskPerson = { employee_id: string; registered: boolean; hours: number };
/**
 * Who could still take a gap: free then. People registered for those hours first, then people who
 * registered anything this week (others are likely away or do not work shifts), then fewest hours.
 */
export function whoToAsk(
  d: ScheduleWeek,
  plan: SchedulePlan,
  picks: Set<string>,
  gap: Gap,
): AskPerson[] {
  const spans = workingSpans(d, picks);
  const hours = monthHours(d, plan, picks, monthOf(gap.date));
  const works = new Set(d.registrations.map((r) => r.employee_id));
  const types = new Map(d.shift_types.map((t) => [t.id, t]));
  return d.employees
    .filter((e) => {
      const busy = plan.people.find((p) => p.employee_id === e.id)?.busy ?? [];
      const taken = [...spans.filter((s) => s.employee_id === e.id), ...busy].filter(
        (s) => s.date === gap.date,
      );
      const leave = d.assignments.some(
        (a) => a.employee_id === e.id && a.date === gap.date && a.leave_reason,
      );
      return !leave && !taken.some((s) => overlaps(s, gap));
    })
    .map((e) => ({
      employee_id: e.id,
      hours: hours.get(e.id) ?? 0,
      registered: d.registrations.some((r) => {
        const t = types.get(r.shift_type_id);
        return r.employee_id === e.id && r.date === gap.date && !!t && overlaps(t, gap);
      }),
    }))
    .sort(
      (a, b) =>
        Number(b.registered) - Number(a.registered) ||
        Number(works.has(b.employee_id)) - Number(works.has(a.employee_id)) ||
        a.hours - b.hours,
    );
}

// ───────── Gợi ý lịch ─────────
/** What one hour of each problem costs. The gaps between them decide what gives way first. */
const COST = {
  belowMin: 1000,
  /** More than DAY_HOURS a day or WEEK_HOURS a week: only to reach "ít nhất". */
  overLimit: 100,
  seventhDay: 160,
  belowWant: 30,
  /** More people than wanted. */
  excess: 12,
  /** Times the squared distance from the average hours. */
  monthEven: 0.04,
  weekEven: 0.01,
  /** Tie-breaks: one long shift rather than two, and a shift the person ticked by name. */
  extraShift: 1,
  /** Waiting hours between two shifts of a day: only to reach "ít nhất". */
  split: 200,
  notTicked: 0.5,
};
const DAY_HOURS = 8.5;
const DAY_HOURS_MAX = 11;
const WEEK_HOURS = 48;

type Option = { spans: Span[]; add: string[]; hours: number; tie: number };

/**
 * Picks to add from tomorrow on. What is in `picks` stays, and nobody is given hours they did not
 * register, or hours of a suggestion the manager took away (`refused`). Starts from the current week and keeps taking the change (one person's
 * day, or two people on the same day) that lowers the cost, until none does.
 */
export function suggestWeek(
  d: ScheduleWeek,
  plan: SchedulePlan,
  picks: Set<string>,
  today: string,
  refused: Set<string> = new Set(),
): Pick[] {
  const days = weekDays(d.week_start);
  const open = days.filter((x) => x > today && needsOn(x, plan.needs).length > 0);
  const typeById = new Map(d.shift_types.map((t) => [t.id, t]));
  const active = d.shift_types.filter((t) => t.active);
  const planOf = new Map(plan.people.map((p) => [p.employee_id, p]));
  const spans = workingSpans(d, picks);
  const people = d.employees
    .map((e) => e.id)
    .filter((id) => d.registrations.some((r) => r.employee_id === id));
  if (people.length === 0 || open.length === 0) return [];

  // options[p][o]: what person p could do on open day o; index 0 = leave the day as it is.
  const options = people.map((id) =>
    open.map((date) => {
      const mine = spans.filter((s) => s.employee_id === id && s.date === date);
      const away = (planOf.get(id)?.busy ?? []).filter((b) => b.date === date);
      const ticked = d.registrations
        .filter((r) => r.employee_id === id && r.date === date)
        .flatMap((r) => typeById.get(r.shift_type_id) ?? []);
      const base: Option = { spans: mine, add: [], hours: sum([...mine, ...away]), tie: 0 };
      const found = [base];
      // A saved shift the person is on leave for blocks the whole day.
      if (d.assignments.some((a) => a.employee_id === id && a.date === date && a.leave_reason))
        return found;
      const no = [...refused].flatMap((k) => {
        const [who, on, type] = k.split("|");
        return who === id && on === date ? (typeById.get(type!) ?? []) : [];
      });
      const free = active.filter(
        (t) => coveredBy(t, ticked) && ![...away, ...no].some((b) => overlaps(b, t)),
      );
      const extend = (o: Option, from: number) => {
        for (let i = from; i < free.length; i++) {
          const t = free[i]!;
          const hours = o.hours + shiftHours(t.start, t.end);
          if (hours > DAY_HOURS_MAX || o.spans.some((s) => overlaps(s, t))) continue;
          const next: Option = {
            spans: [...o.spans, t],
            add: [...o.add, t.id],
            hours,
            tie:
              o.tie +
              (o.spans.length ? COST.extraShift : 0) +
              (ticked.includes(t) ? 0 : COST.notTicked),
          };
          found.push(inOneGo(next.spans) ? next : { ...next, tie: next.tie + COST.split });
          extend(next, i + 1);
        }
      };
      extend(base, 0);
      return found;
    }),
  );

  // Coverage is counted between the times at which anything starts or ends.
  const others = open.map((date) =>
    spans.filter((s) => s.date === date && !people.includes(s.employee_id)),
  );
  const slots = open.map((date, o) => {
    const needs = needsOn(date, plan.needs);
    const all = [
      ...needs,
      ...others[o]!,
      ...options.flatMap((byDay) => byDay[o]!.flatMap((x) => x.spans)),
    ];
    const cuts = [...new Set(all.flatMap((s) => [s.start, s.end]))].sort();
    return cuts.slice(0, -1).map((start, i) => {
      const end = cuts[i + 1]!;
      const need = needs.find((n) => n.start <= start && n.end >= end);
      return {
        start,
        end,
        hours: shiftHours(start, end),
        want: need?.want ?? 0,
        min: need?.min ?? 0,
      };
    });
  });
  const cover = (o: number, list: Span[]) =>
    slots[o]!.map((s) => list.filter((x) => x.start <= s.start && x.end >= s.end).length);
  const covers = options.map((byDay) => byDay.map((list, o) => list.map((x) => cover(o, x.spans))));
  const dayCost = (o: number, have: number[]) =>
    slots[o]!.reduce(
      (c, s, i) =>
        c +
        s.hours *
          (COST.belowMin * Math.max(0, s.min - have[i]!) +
            COST.belowWant * Math.max(0, s.want - have[i]!) +
            COST.excess * Math.max(0, have[i]! - s.want)),
      0,
    );

  const months = [...new Set(days.map(monthOf))];
  const start = evenStart(d, plan, people, months);
  const choice = people.map(() => open.map(() => 0));
  const have = open.map((_, o) => {
    const n = cover(o, others[o]!);
    people.forEach((_, p) => covers[p]![o]![0]!.forEach((c, i) => (n[i]! += c)));
    return n;
  });
  // Hours and days of this week that the search cannot change (past days, days without numbers).
  const fixedDays = days.filter((x) => !open.includes(x));
  const fixed = people.map((id) =>
    fixedDays.map((date) => ({
      date,
      hours: sum(
        [...spans.filter((s) => s.employee_id === id), ...(planOf.get(id)?.busy ?? [])].filter(
          (s) => s.date === date,
        ),
      ),
    })),
  );
  const load = (p: number, row: number[]) => {
    const month = months.map((m) => start.get(m)![p]!);
    let week = 0;
    let worked = 0;
    let limits = 0;
    const add = (date: string, hours: number) => {
      if (hours <= 0) return;
      week += hours;
      worked += 1;
      month[months.indexOf(monthOf(date))]! += hours;
      limits += COST.overLimit * Math.max(0, hours - DAY_HOURS);
    };
    fixed[p]!.forEach((f) => add(f.date, f.hours));
    row.forEach((x, o) => {
      const opt = options[p]![o]![x]!;
      add(open[o]!, opt.hours);
      limits += opt.tie;
    });
    limits += COST.overLimit * Math.max(0, week - WEEK_HOURS);
    if (worked > 6) limits += COST.seventhDay;
    return { month, week, limits };
  };
  const loads = people.map((_, p) => load(p, choice[p]!));
  // What a person's week looks like with option x on day o; forgotten when their choice changes.
  const tried = people.map(() => new Map<string, ReturnType<typeof load>>());
  const loadWith = (p: number, o: number, x: number) => {
    const key = `${o}|${x}`;
    let l = tried[p]!.get(key);
    if (!l) {
      const row = [...choice[p]!];
      row[o] = x;
      tried[p]!.set(key, (l = load(p, row)));
    }
    return l;
  };
  const peopleCost = (l: typeof loads) =>
    l.reduce((c, x) => c + x.limits, 0) +
    COST.weekEven * spread(l.map((x) => x.week)) +
    months.reduce((c, _, m) => c + COST.monthEven * spread(l.map((x) => x.month[m]!)), 0);

  const dayNow = open.map((_, o) => dayCost(o, have[o]!));
  let peopleNow = peopleCost(loads);
  /** Tries new options on day o; keeps them when the week gets cheaper. */
  const attempt = (o: number, changes: [number, number][]) => {
    const n = [...have[o]!];
    for (const [p, x] of changes) {
      const was = covers[p]![o]![choice[p]![o]!]!;
      const will = covers[p]![o]![x]!;
      for (let i = 0; i < n.length; i++) n[i]! += will[i]! - was[i]!;
    }
    const day = dayCost(o, n);
    const next = [...loads];
    for (const [p, x] of changes) next[p] = loadWith(p, o, x);
    const cost = peopleCost(next);
    if (day + cost >= dayNow[o]! + peopleNow - 1e-6) return false;
    for (const [p, x] of changes) {
      choice[p]![o] = x;
      loads[p] = next[p]!;
      tried[p]!.clear();
    }
    have[o] = n;
    dayNow[o] = day;
    peopleNow = cost;
    return true;
  };
  for (let better = true, round = 0; better && round < 60; round++) {
    better = false;
    for (let o = 0; o < open.length; o++) {
      for (let p = 0; p < people.length; p++)
        for (let x = 0; x < options[p]![o]!.length; x++)
          if (x !== choice[p]![o] && attempt(o, [[p, x]])) better = true;
    }
    if (better) continue;
    for (let o = 0; o < open.length; o++)
      for (let p = 0; p < people.length; p++)
        for (let q = p + 1; q < people.length; q++)
          for (let x = 0; x < options[p]![o]!.length; x++)
            for (let y = 0; y < options[q]![o]!.length; y++)
              if (
                x !== choice[p]![o] &&
                y !== choice[q]![o] &&
                attempt(o, [
                  [p, x],
                  [q, y],
                ])
              )
                better = true;
  }
  return people.flatMap((employee_id, p) =>
    open.flatMap((date, o) =>
      options[p]![o]![choice[p]![o]!]!.add.map((shift_type_id) => ({
        employee_id,
        date,
        shift_type_id,
      })),
    ),
  );
}

function sum(list: Span[]) {
  return list.reduce((s, x) => s + shiftHours(x.start, x.end), 0);
}
/** No waiting hours between two shifts of the same day. */
function inOneGo(list: Span[]) {
  const s = [...list].sort((a, b) => a.start.localeCompare(b.start));
  return s.every((x, i) => i === 0 || s[i - 1]!.end === x.start);
}
/** Sum of squared distances from the average. */
function spread(v: number[]) {
  const total = v.reduce((a, b) => a + b, 0);
  return v.reduce((a, b) => a + b * b, 0) - (total * total) / v.length;
}
/**
 * Hours each month starts from. Somebody who joined during the month is treated as if they had
 * worked the average until then, or they would be given everything to catch up.
 */
function evenStart(d: ScheduleWeek, plan: SchedulePlan, people: string[], months: string[]) {
  const out = new Map<string, number[]>();
  for (const m of months) {
    const rows = people.map((id) => plan.people.find((p) => p.employee_id === id));
    const joined = (r: PlanPerson | undefined) =>
      r?.start_date && monthOf(r.start_date) === m ? dayNumber(r.start_date) - 1 : 0;
    const whole = rows.filter((r) => joined(r) === 0).map((r) => r?.hours[m] ?? 0);
    const average = whole.length ? whole.reduce((a, b) => a + b, 0) / whole.length : 0;
    // Days of the month before this week: those hours were earned in.
    const passed =
      monthOf(d.week_start) === m
        ? dayNumber(d.week_start) - 1
        : monthOf(addDays(d.week_start, -1)) === m
          ? dayNumber(addDays(d.week_start, -1))
          : 0;
    out.set(
      m,
      rows.map((r) => {
        const missed = passed > 0 ? Math.min(1, joined(r) / passed) : 0;
        return (r?.hours[m] ?? 0) + average * missed;
      }),
    );
  }
  return out;
}
