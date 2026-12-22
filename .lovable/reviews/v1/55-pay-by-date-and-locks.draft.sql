BEGIN;
-- 55: pay by date, locked months and the other database fixes from the 2026-12-22 audit.
--   L5/L6/L14/D6  one pay calculation (v1_pay_calc) for Bảng lương, "Lương của bạn" and Ứng lương:
--                 each day uses the pay rate in force that day; monthly pay counts only employed days at that store.
--   L9   a month whose bonus or payroll sheet is submitted/approved can no longer be changed underneath it.
--   L10  nobody decides a violation about themselves (Owner excepted).
--   L11  recalculating a payroll drops people who no longer belong; negative pay and worked-but-no-salary block "Gửi duyệt".
--   L12  saving a schedule on top of somebody else's newer version is refused (brewsip_schedule_save_checked).
--   L13  correcting Vào/Ra re-evaluates the late/early marks, their violations and the overtime decision.
--   L15  a locked login is inactive at once; three functions now check it.
--   L17  default dates use Vietnam time. L18 the old punch function asks for the reason too.
--   L19  Owner can read what a log entry changed. R2 one open punch at a time. R3 no stale raise approval.
--   Owner decision 4: a manager with "Xem lương" no longer sees the pay of Partner / Operating Partner / Owner.
-- Needs 54. Apply on Staging first; Production only after the Owner accepts.

-- ---------------------------------------------------------------- 1. history needed to pay by date
CREATE TABLE IF NOT EXISTS private.employee_home_history(
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  employee_id uuid NOT NULL REFERENCES public.employees(id),
  old_store_id uuid, store_id uuid NOT NULL REFERENCES public.stores(id),
  from_date date NOT NULL, created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS employee_home_history_emp ON private.employee_home_history(employee_id);

CREATE TABLE IF NOT EXISTS private.store_link_pay_history(
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  employee_id uuid NOT NULL REFERENCES public.employees(id), store_id uuid NOT NULL REFERENCES public.stores(id),
  old_base_salary numeric, old_hourly_rate numeric, base_salary numeric NOT NULL, hourly_rate numeric NOT NULL,
  effective_date date NOT NULL, changed_by uuid, created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS store_link_pay_history_emp ON private.store_link_pay_history(employee_id, store_id);
ALTER TABLE private.employee_home_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.store_link_pay_history ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.employee_home_history, private.store_link_pay_history FROM PUBLIC, anon, authenticated;

-- Past store changes, from the change log.
INSERT INTO private.employee_home_history(employee_id, old_store_id, store_id, from_date, created_at)
SELECT l.record_id, (l.old_data->>'store_id')::uuid, (l.new_data->>'store_id')::uuid,
  (l.created_at AT TIME ZONE 'Asia/Ho_Chi_Minh')::date, l.created_at
FROM public.audit_logs l
JOIN public.employees e ON e.id = l.record_id
JOIN public.stores s ON s.id::text = l.new_data->>'store_id'
WHERE l.table_name = 'employees' AND l.old_data->>'store_id' IS NOT NULL
  AND l.old_data->>'store_id' IS DISTINCT FROM l.new_data->>'store_id'
  AND NOT EXISTS (SELECT 1 FROM private.employee_home_history h WHERE h.employee_id = l.record_id)
ORDER BY l.created_at;

CREATE OR REPLACE FUNCTION private.v1_home_history() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  IF NEW.store_id IS DISTINCT FROM OLD.store_id THEN
    INSERT INTO private.employee_home_history(employee_id, old_store_id, store_id, from_date)
    VALUES (NEW.id, OLD.store_id, NEW.store_id, private.v1_now_vn()::date);
  END IF;
  RETURN NEW;
END $function$;
CREATE OR REPLACE TRIGGER trg_employee_home_history AFTER UPDATE OF store_id ON public.employees
  FOR EACH ROW EXECUTE FUNCTION private.v1_home_history();

-- A second-store link that is switched off stops its monthly pay from the next day.
CREATE OR REPLACE FUNCTION private.v1_link_pay_history() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE eff date := nullif(current_setting('brewsip.link_effective', true), '')::date; today date := private.v1_now_vn()::date;
  ob numeric; nb numeric := CASE WHEN NEW.is_active THEN NEW.base_salary ELSE 0 END;
BEGIN
  IF TG_OP = 'INSERT' THEN
    -- No date given: the pay counts for the whole month, as before.
    IF eff IS NOT NULL THEN
      INSERT INTO private.store_link_pay_history(employee_id, store_id, old_base_salary, old_hourly_rate, base_salary, hourly_rate, effective_date, changed_by)
      VALUES (NEW.employee_id, NEW.store_id, 0, NEW.hourly_rate, nb, NEW.hourly_rate, eff, auth.uid());
    END IF;
    RETURN NEW;
  END IF;
  ob := CASE WHEN OLD.is_active THEN OLD.base_salary ELSE 0 END;
  IF ob IS DISTINCT FROM nb OR OLD.hourly_rate IS DISTINCT FROM NEW.hourly_rate THEN
    INSERT INTO private.store_link_pay_history(employee_id, store_id, old_base_salary, old_hourly_rate, base_salary, hourly_rate, effective_date, changed_by)
    VALUES (NEW.employee_id, NEW.store_id, ob, OLD.hourly_rate, nb, NEW.hourly_rate,
      coalesce(eff, CASE WHEN OLD.is_active AND NOT NEW.is_active THEN today + 1 ELSE today END), auth.uid());
  END IF;
  RETURN NEW;
END $function$;
CREATE OR REPLACE TRIGGER trg_store_link_pay_history AFTER INSERT OR UPDATE ON public.employee_store_links
  FOR EACH ROW EXECUTE FUNCTION private.v1_link_pay_history();

-- ---------------------------------------------------------------- 2. pay by date
-- The pay timeline of a person: home-store pay (_store null) or the pay of a second-store link.
-- History rows are replayed in the order they were entered: a later entry replaces everything from its date on;
-- an entry that keeps the amounts ("Đổi ngày áp dụng") moves the start of the entry before it.
-- Days before the first entry use the old amounts, or the first amounts when nothing was entered before.
CREATE OR REPLACE FUNCTION private.v1_pay_segments(_employee uuid, _store uuid)
RETURNS TABLE(from_date date, hourly numeric, base numeric)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE h record; ds date[] := '{}'; hs numeric[] := '{}'; bs numeric[] := '{}'; h0 numeric; b0 numeric; first boolean := true; n int;
BEGIN
  FOR h IN
    SELECT x.old_hourly_rate oh, x.old_base_salary ob, x.hourly_rate nh, x.base_salary nb, x.effective_date d, x.created_at c, x.id::text k
    FROM public.employee_compensation_history x WHERE _store IS NULL AND x.employee_id = _employee
    UNION ALL
    SELECT y.old_hourly_rate, y.old_base_salary, y.hourly_rate, y.base_salary, y.effective_date, y.created_at, lpad(y.id::text, 20, '0')
    FROM private.store_link_pay_history y WHERE _store IS NOT NULL AND y.employee_id = _employee AND y.store_id = _store
    ORDER BY c, k
  LOOP
    IF first THEN
      first := false;
      IF h.oh IS NULL AND h.ob IS NULL THEN h0 := h.nh; b0 := h.nb; ELSE h0 := h.oh; b0 := h.ob; END IF;
    ELSIF h.oh IS NOT DISTINCT FROM h.nh AND h.ob IS NOT DISTINCT FROM h.nb AND cardinality(ds) > 0 THEN
      n := cardinality(ds) - 1; ds := ds[1:n]; hs := hs[1:n]; bs := bs[1:n];
    END IF;
    WHILE cardinality(ds) > 0 AND ds[cardinality(ds)] >= h.d LOOP
      n := cardinality(ds) - 1; ds := ds[1:n]; hs := hs[1:n]; bs := bs[1:n];
    END LOOP;
    ds := ds || h.d; hs := hs || h.nh; bs := bs || h.nb;
  END LOOP;
  IF first THEN
    IF _store IS NULL THEN
      RETURN QUERY SELECT '-infinity'::date, coalesce(c.hourly_rate, 0), coalesce(c.base_salary, 0)
        FROM public.employee_compensation c WHERE c.employee_id = _employee;
    ELSE
      RETURN QUERY SELECT '-infinity'::date, l.hourly_rate, CASE WHEN l.is_active THEN l.base_salary ELSE 0 END
        FROM public.employee_store_links l WHERE l.employee_id = _employee AND l.store_id = _store;
    END IF;
    RETURN;
  END IF;
  RETURN QUERY SELECT '-infinity'::date, coalesce(h0, 0), coalesce(b0, 0)
    UNION ALL SELECT u.d, coalesce(u.h, 0), coalesce(u.b, 0) FROM unnest(ds, hs, bs) AS u(d, h, b);
END $function$;

-- One row per day: the rate in force at this store and whether monthly pay counts.
CREATE OR REPLACE FUNCTION private.v1_pay_days(_employee uuid, _store uuid, _from date, _to date)
RETURNS TABLE(day date, hourly numeric, base numeric, counts boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  WITH e AS (SELECT * FROM public.employees WHERE id = _employee),
  hs AS MATERIALIZED (SELECT * FROM private.v1_pay_segments(_employee, NULL)),
  ls AS MATERIALIZED (SELECT * FROM private.v1_pay_segments(_employee, _store)),
  mv AS MATERIALIZED (SELECT * FROM private.employee_home_history WHERE employee_id = _employee),
  ev AS MATERIALIZED (SELECT * FROM public.employee_status_events WHERE employee_id = _employee),
  d AS (
    SELECT g::date AS day, coalesce(
      (SELECT m.store_id FROM mv m WHERE m.from_date <= g::date ORDER BY m.from_date DESC, m.id DESC LIMIT 1),
      (SELECT m.old_store_id FROM mv m ORDER BY m.id LIMIT 1), (SELECT e.store_id FROM e)) = _store AS home,
      (SELECT e.start_date IS NULL OR e.start_date <= g::date FROM e) AND coalesce(
        (SELECT v.action FROM ev v WHERE (v.action = 'resigned' AND v.effective_date < g::date) OR (v.action = 'rehired' AND v.effective_date <= g::date)
         ORDER BY v.effective_date DESC, v.created_at DESC LIMIT 1), '') <> 'resigned' AS employed
    FROM generate_series(_from, _to, interval '1 day') g)
  SELECT d.day,
    -- Hours worked at a store that is neither home nor a second store that day (after a move) use the home rate.
    coalesce(CASE WHEN NOT d.home AND EXISTS (SELECT 1 FROM ls) THEN l.hourly ELSE h.hourly END, 0),
    coalesce(CASE WHEN d.home THEN h.base ELSE l.base END, 0), d.employed
  FROM d
  LEFT JOIN LATERAL (SELECT hs.hourly, hs.base FROM hs WHERE hs.from_date <= d.day ORDER BY hs.from_date DESC LIMIT 1) h ON true
  LEFT JOIN LATERAL (SELECT ls.hourly, ls.base FROM ls WHERE ls.from_date <= d.day ORDER BY ls.from_date DESC LIMIT 1) l ON true
$function$;

CREATE OR REPLACE FUNCTION private.v1_money(_n numeric) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path TO '' AS $function$ SELECT replace(to_char(round(_n), 'FM999,999,999,999'), ',', '.') $function$;

-- What one person has earned at one store from the first of a month up to _upto (same month).
CREATE OR REPLACE FUNCTION private.v1_pay_calc(_employee uuid, _store uuid, _d0 date, _upto date)
RETURNS TABLE(rate numeric, salary numeric, base_days integer, base_earned numeric, hours numeric, ot_hours numeric,
  hour_pay numeric, ot_base numeric, pay_note text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  WITH dim AS (SELECT extract(day FROM (_d0 + interval '1 month' - interval '1 day'))::int AS n),
  d AS MATERIALIZED (SELECT * FROM private.v1_pay_days(_employee, _store, _d0, _upto)),
  b AS (
    SELECT count(*) FILTER (WHERE d.counts AND d.base > 0)::int AS days, coalesce(sum(d.base) FILTER (WHERE d.counts), 0) AS total,
      (array_agg(d.hourly ORDER BY d.day DESC))[1] AS hourly, (array_agg(d.base ORDER BY d.day DESC))[1] AS base, max(d.base) AS top
    FROM d),
  q AS (
    SELECT coalesce(sum(z.mins), 0) AS mins, coalesce(sum(z.ot), 0) AS ot,
      coalesce(sum(z.mins * z.hourly), 0) AS mins_pay, coalesce(sum(z.ot * z.hourly), 0) AS ot_pay
    FROM (SELECT private.v1_att_minutes(r) AS mins, private.v1_att_ot(r) AS ot, d.hourly
          FROM public.attendance_records r JOIN d ON d.day = r.work_date
          WHERE r.employee_id = _employee AND r.store_id = _store AND r.work_date BETWEEN _d0 AND _upto AND r.check_in_at IS NOT NULL) z),
  -- Saved "Nhập giờ làm" (checked by a manager) wins over QR; its hours are paid at the average rate of the days worked.
  t AS (SELECT x.hours, x.ot_hours FROM public.monthly_timesheets x
        WHERE x.employee_id = _employee AND x.store_id = _store AND x.month = to_char(_d0, 'YYYY-MM')),
  v AS (
    SELECT coalesce((SELECT t.hours FROM t), round(q.mins / 60.0, 2)) AS hours, coalesce((SELECT t.ot_hours FROM t), round(q.ot / 60.0, 2)) AS ot_hours,
      CASE WHEN q.mins > 0 THEN q.mins_pay / q.mins ELSE b.hourly END AS avg_rate,
      CASE WHEN q.ot > 0 THEN q.ot_pay / q.ot WHEN q.mins > 0 THEN q.mins_pay / q.mins ELSE b.hourly END AS avg_ot
    FROM q, b),
  c AS (
    SELECT d.day, d.hourly, d.base, lag(d.hourly) OVER w AS h0, lag(d.base) OVER w AS b0 FROM d WINDOW w AS (ORDER BY d.day))
  SELECT b.hourly, b.base, b.days, round(b.total / dim.n), v.hours, v.ot_hours, round(v.hours * v.avg_rate), v.ot_hours * v.avg_ot,
    nullif(concat_ws('; ',
      (SELECT string_agg(format('Lương giờ từ %s: %s → %s đ', to_char(c.day, 'DD/MM'), private.v1_money(c.h0), private.v1_money(c.hourly)), '; ' ORDER BY c.day)
       FROM c WHERE c.h0 IS NOT NULL AND c.h0 <> c.hourly),
      (SELECT string_agg(format('Lương cứng từ %s: %s → %s đ', to_char(c.day, 'DD/MM'), private.v1_money(c.b0), private.v1_money(c.base)), '; ' ORDER BY c.day)
       FROM c WHERE c.b0 IS NOT NULL AND c.b0 <> c.base),
      CASE WHEN b.top > 0 AND b.days < _upto - _d0 + 1 THEN format('Lương cứng tính %s/%s ngày', b.days, dim.n) END), '')
  FROM b, q, v, dim
$function$;

-- Everyone who has something to be paid at this store this month.
CREATE OR REPLACE FUNCTION private.v1_payroll_people(_store uuid, _month text)
RETURNS TABLE(employee_id uuid, employee_name text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  WITH d AS (SELECT to_date(_month || '-01','YYYY-MM-DD') AS d0, (to_date(_month || '-01','YYYY-MM-DD') + interval '1 month')::date - 1 AS d1)
  SELECT e.id, e.full_name FROM public.employees e, d
  WHERE private.v1_works_at(e.id, _store)
    OR EXISTS (SELECT 1 FROM public.monthly_timesheets t WHERE t.employee_id=e.id AND t.store_id=_store AND t.month=_month)
    OR EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.employee_id=e.id AND r.store_id=_store
                 AND r.work_date BETWEEN d.d0 AND d.d1 AND r.check_in_at IS NOT NULL)
    OR EXISTS (SELECT 1 FROM public.salary_advances v WHERE v.employee_id=e.id AND v.store_id=_store AND v.month=_month AND v.status='approved')
    -- Left or moved during the month: monthly pay up to that day is still owed here.
    OR ((EXISTS (SELECT 1 FROM public.employee_status_events s WHERE s.employee_id=e.id AND s.action='resigned' AND s.effective_date >= d.d0)
         OR EXISTS (SELECT 1 FROM private.employee_home_history h WHERE h.employee_id=e.id AND h.old_store_id=_store AND h.from_date > d.d0))
        AND (e.store_id=_store OR EXISTS (SELECT 1 FROM private.employee_home_history h WHERE h.employee_id=e.id AND h.old_store_id=_store))
        AND (SELECT c.base_earned FROM private.v1_pay_calc(e.id, _store, d.d0, d.d1) c) > 0)
    -- A second store that was switched off during (or after) the month.
    OR (EXISTS (SELECT 1 FROM private.store_link_pay_history h WHERE h.employee_id=e.id AND h.store_id=_store AND h.effective_date > d.d0)
        AND (SELECT c.base_earned FROM private.v1_pay_calc(e.id, _store, d.d0, d.d1) c) > 0)
$function$;

ALTER TABLE public.payroll_lines ADD COLUMN IF NOT EXISTS pay_note text;

CREATE OR REPLACE FUNCTION private.v1_payroll_rows(_store uuid, _month text)
RETURNS TABLE(employee_id uuid, employee_name text, pay_type text, hourly_rate numeric, base_salary numeric, hours numeric, ot_hours numeric,
  base_pay numeric, ot_pay numeric, meal_count integer, meal_pay numeric, bonus numeric, advance numeric, pay_note text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  WITH st AS (SELECT * FROM public.payroll_settings LIMIT 1),
  d AS (SELECT to_date(_month || '-01','YYYY-MM-DD') AS d0, (to_date(_month || '-01','YYYY-MM-DD') + interval '1 month')::date - 1 AS d1),
  blk AS (
    -- Meal allowance (40): published shifts with a check-in, joined into blocks of back-to-back shifts
    -- (next start at most 15 min after the previous end). Each full meal_min_hours of a block = 1 meal.
    SELECT g.employee_id, sum(g.mins) AS mins FROM (
      SELECT s.employee_id, s.work_date, s.mins,
        sum(s.brk) OVER (PARTITION BY s.employee_id, s.work_date ORDER BY s.start_time) AS grp
      FROM (
        SELECT a.employee_id, a.work_date, a.start_time, extract(epoch FROM a.end_time - a.start_time) / 60.0 AS mins,
          CASE WHEN a.start_time <= lag(a.end_time) OVER w + interval '15 minutes' THEN 0 ELSE 1 END AS brk
        FROM public.schedule_assignments a JOIN public.schedule_weeks wk ON wk.id=a.week_id AND wk.status='published', d
        WHERE a.store_id=_store AND a.work_date BETWEEN d.d0 AND d.d1
          AND EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id AND r.check_in_at IS NOT NULL)
        WINDOW w AS (PARTITION BY a.employee_id, a.work_date ORDER BY a.start_time)
      ) s
    ) g GROUP BY g.employee_id, g.work_date, g.grp
  ), meal AS (
    SELECT b.employee_id, sum(CASE WHEN (SELECT meal_min_hours FROM st) <= 0 THEN 1
      ELSE floor(b.mins / 60.0 / (SELECT meal_min_hours FROM st)) END)::int AS meals
    FROM blk b GROUP BY b.employee_id
  ),
  x AS (
    SELECT p.employee_id AS id, p.employee_name, c.*,
      coalesce(m.meals, 0) AS meals,
      coalesce((SELECT l.total FROM public.monthly_bonus_lines l JOIN public.monthly_bonus_sheets b ON b.id=l.sheet_id
        WHERE b.store_id=_store AND b.month=_month AND b.status='approved' AND l.employee_id=p.employee_id), 0) AS bonus,
      coalesce((SELECT sum(v.amount) FROM public.salary_advances v
        WHERE v.employee_id=p.employee_id AND v.store_id=_store AND v.month=_month AND v.status='approved'), 0) AS advance
    FROM private.v1_payroll_people(_store, _month) p CROSS JOIN d
    CROSS JOIN LATERAL private.v1_pay_calc(p.employee_id, _store, d.d0, d.d1) c
    LEFT JOIN meal m ON m.employee_id=p.employee_id
  )
  SELECT x.id, x.employee_name,
    CASE WHEN x.rate > 0 AND (x.salary > 0 OR x.base_earned > 0) THEN 'mixed' WHEN x.rate > 0 THEN 'hourly' WHEN x.salary > 0 OR x.base_earned > 0 THEN 'monthly' ELSE 'none' END,
    x.rate, x.salary, x.hours, x.ot_hours, x.base_earned + x.hour_pay, round(x.ot_base * (SELECT ot_multiplier FROM st)),
    x.meals, x.meals * (SELECT meal_allowance FROM st), x.bonus, x.advance, x.pay_note
  FROM x
$function$;

-- Kept with its old shape for anything that still calls it.
CREATE OR REPLACE FUNCTION private.v1_payroll_compute(_store uuid, _month text)
 RETURNS TABLE(employee_id uuid, employee_name text, pay_type text, hourly_rate numeric, base_salary numeric, hours numeric, ot_hours numeric, base_pay numeric, ot_pay numeric, meal_count integer, meal_pay numeric, bonus numeric, advance numeric)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT r.employee_id, r.employee_name, r.pay_type, r.hourly_rate, r.base_salary, r.hours, r.ot_hours, r.base_pay, r.ot_pay,
    r.meal_count, r.meal_pay, r.bonus, r.advance FROM private.v1_payroll_rows(_store, _month) r
$function$;

CREATE OR REPLACE FUNCTION private.v1_pay_line_json(l public.payroll_lines)
 RETURNS jsonb LANGUAGE sql STABLE SET search_path TO '' AS $function$
  SELECT jsonb_build_object('employee_id', l.employee_id, 'full_name', l.employee_name, 'pay_type', l.pay_type,
    'hourly_rate', l.hourly_rate, 'base_salary', l.base_salary, 'hours', l.hours, 'ot_hours', l.ot_hours,
    'base_pay', l.base_pay, 'ot_pay', l.ot_pay, 'meal_count', l.meal_count, 'meal_pay', l.meal_pay, 'bonus', l.bonus,
    'advance', l.advance, 'adjust', l.adjust, 'adjust_reason', l.adjust_reason, 'total', l.total, 'pay_note', l.pay_note)
$function$;

-- ---------------------------------------------------------------- 3. locked months
CREATE OR REPLACE FUNCTION private.v1_month_locked(_store uuid, _date date) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id=_store AND b.month=to_char(_date,'YYYY-MM') AND b.status IN ('submitted','approved'))
    OR EXISTS (SELECT 1 FROM public.payroll_sheets p WHERE p.store_id=_store AND p.month=to_char(_date,'YYYY-MM') AND p.status IN ('submitted','approved'))
$function$;

CREATE OR REPLACE FUNCTION private.v1_require_open(_store uuid, _date date) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  IF private.v1_month_locked(_store, _date) THEN
    RAISE EXCEPTION 'Bảng thưởng hoặc bảng lương tháng % đã gửi duyệt hoặc đã chốt. Mở lại bảng đó trước khi sửa.', to_char(_date, 'MM/YYYY');
  END IF;
END $function$;

-- ---------------------------------------------------------------- 4. corrected times: marks follow
CREATE OR REPLACE FUNCTION private.v1_att_remark(_record uuid, _old_in timestamptz, _old_out timestamptz) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE r public.attendance_records; was text; why text; n int;
BEGIN
  SELECT * INTO r FROM public.attendance_records WHERE id=_record;
  IF r.assignment_id IS NULL THEN RETURN; END IF;
  IF r.late_status IS NOT NULL AND r.check_in_at IS DISTINCT FROM _old_in THEN
    was := r.late_status; why := r.late_reason; n := private.v1_att_late(r);
    IF was = 'unexcused' OR n <= 10 THEN
      PERFORM public.brewsip_attendance_late(r.id, 'clear', 'sửa giờ chấm công');
      IF n > 10 THEN PERFORM public.brewsip_attendance_late(r.id, was, why); END IF;
    END IF;
  END IF;
  IF r.early_status IS NOT NULL AND r.check_out_at IS DISTINCT FROM _old_out THEN
    was := r.early_status; why := r.early_reason; n := private.v1_att_early(r);
    IF was = 'unexcused' OR n <= private.v1_ot_auto_max() THEN
      PERFORM public.brewsip_attendance_early(r.id, 'clear', 'sửa giờ chấm công');
      IF n > private.v1_ot_auto_max() THEN PERFORM public.brewsip_attendance_early(r.id, was, why); END IF;
    END IF;
  END IF;
  -- An overtime decision was about the old times, so it is asked again.
  IF r.ot_reason IS NOT NULL AND (r.check_in_at, r.check_out_at) IS DISTINCT FROM (_old_in, _old_out) THEN
    UPDATE public.attendance_records SET ot_minutes=0, ot_reason=NULL, ot_by=NULL, ot_at=NULL WHERE id=r.id;
  END IF;
END $function$;

-- ---------------------------------------------------------------- 5. new entry points
-- Refuses to save over a version the person has not seen. _expected null = the week had no schedule when it was opened.
CREATE OR REPLACE FUNCTION public.brewsip_schedule_save_checked(_store uuid, _week date, _items jsonb, _expected timestamptz) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE w public.schedule_weeks;
BEGIN
  IF NOT private.v1_sched_admin(_store) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được xếp lịch' USING ERRCODE='42501'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('schedule:' || _store || _week, 0));
  SELECT * INTO w FROM public.schedule_weeks WHERE store_id=_store AND week_start=_week FOR UPDATE;
  IF w.id IS NOT NULL AND w.updated_at IS DISTINCT FROM _expected THEN
    RAISE EXCEPTION 'Lịch tuần này vừa được % sửa lúc %. Tải lại lịch mới rồi xếp tiếp để không ghi đè.',
      coalesce(private.v1_person_label(w.updated_by), 'người khác'), to_char(w.updated_at AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM');
  END IF;
  PERFORM public.brewsip_schedule_save(_store, _week, _items);
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_store_link_save_from(_employee uuid, _store uuid, _position text, _base numeric, _hourly numeric,
  _active boolean, _note text, _effective date) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  IF _effective IS NOT NULL AND _effective NOT BETWEEN private.v1_now_vn()::date - 366 AND private.v1_now_vn()::date + 366 THEN
    RAISE EXCEPTION 'Ngày áp dụng quá xa'; END IF;
  PERFORM set_config('brewsip.link_effective', coalesce(_effective::text, ''), true);
  PERFORM public.brewsip_store_link_save(_employee, _store, _position, _base, _hourly, _active, _note);
  PERFORM set_config('brewsip.link_effective', '', true);
END $function$;

-- Several days of attendance in one request.
CREATE OR REPLACE FUNCTION public.brewsip_attendance_range(_store uuid, _from date, _to date) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  IF _from IS NULL OR _to IS NULL OR _to < _from OR _to - _from > 40 THEN RAISE EXCEPTION 'Khoảng ngày không hợp lệ (tối đa 41 ngày)'; END IF;
  RETURN (SELECT jsonb_agg(public.brewsip_attendance_day(_store, g::date) ORDER BY g) FROM generate_series(_from, _to, interval '1 day') g);
END $function$;

-- What one log entry changed: only the fields that differ.
CREATE OR REPLACE FUNCTION public.brewsip_admin_audit_changes(_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  PERFORM private.v1_require_owner();
  RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('field', k.key, 'old', left(l.old_data->>k.key, 300), 'new', left(l.new_data->>k.key, 300)) ORDER BY k.key), '[]'::jsonb)
    FROM public.audit_logs l CROSS JOIN LATERAL jsonb_object_keys(coalesce(l.old_data, '{}'::jsonb) || coalesce(l.new_data, '{}'::jsonb)) AS k(key)
    WHERE l.id=_id AND l.old_data->k.key IS DISTINCT FROM l.new_data->k.key
      AND k.key NOT IN ('id', 'created_at', 'updated_at', 'token_hash', 'bound_hash', 'code_key'));
END $function$;

CREATE INDEX IF NOT EXISTS attendance_records_employee_date ON public.attendance_records(employee_id, work_date);
ALTER TABLE public.violation_records ALTER COLUMN incident_date SET DEFAULT ((now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date);
ALTER TABLE public.employee_compensation_history ALTER COLUMN effective_date SET DEFAULT ((now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date);

-- ---------------------------------------------------------------- 6. changes inside existing functions
CREATE FUNCTION pg_temp.patch(_fn regprocedure, _old text, _new text, _times int) RETURNS void LANGUAGE plpgsql AS $p$
DECLARE d text := pg_get_functiondef(_fn);
BEGIN
  IF (length(d) - length(replace(d, _old, ''))) / length(_old) <> _times THEN RAISE EXCEPTION '55: % is not the expected version', _fn; END IF;
  EXECUTE replace(d, _old, _new);
END $p$;
SELECT pg_temp.patch('public.brewsip_attendance_fix(uuid,uuid,uuid,uuid,date,timestamptz,timestamptz,text)', $q$    PERFORM private.v1_not_self(r.employee_id);
$q$, $q$    PERFORM private.v1_not_self(r.employee_id);
    PERFORM private.v1_require_open(r.store_id, r.work_date);
$q$, 1);
SELECT pg_temp.patch('public.brewsip_attendance_fix(uuid,uuid,uuid,uuid,date,timestamptz,timestamptz,text)', $q$    PERFORM private.v1_att_pay_by_fix(r.id);
    RETURN r.id;$q$, $q$    PERFORM private.v1_att_pay_by_fix(r.id);
    PERFORM private.v1_att_remark(r.id, r.check_in_at, r.check_out_at);
    RETURN r.id;$q$, 1);
SELECT pg_temp.patch('public.brewsip_attendance_fix(uuid,uuid,uuid,uuid,date,timestamptz,timestamptz,text)', $q$  PERFORM private.v1_not_self(coalesce(a.employee_id, _employee));
$q$, $q$  PERFORM private.v1_not_self(coalesce(a.employee_id, _employee));
  PERFORM private.v1_require_open(_store, coalesce(a.work_date, _date));
$q$, 1);
SELECT pg_temp.patch('public.brewsip_attendance_late(uuid,text,text)', $q$  PERFORM private.v1_not_self(r.employee_id);
$q$, $q$  PERFORM private.v1_not_self(r.employee_id);
  PERFORM private.v1_require_open(r.store_id, r.work_date);
$q$, 1);
SELECT pg_temp.patch('public.brewsip_attendance_early(uuid,text,text)', $q$  PERFORM private.v1_not_self(r.employee_id);
$q$, $q$  PERFORM private.v1_not_self(r.employee_id);
  PERFORM private.v1_require_open(r.store_id, r.work_date);
$q$, 1);
SELECT pg_temp.patch('public.brewsip_attendance_ot(uuid,integer,text)', $q$  PERFORM private.v1_not_self(r.employee_id);
$q$, $q$  PERFORM private.v1_not_self(r.employee_id);
  PERFORM private.v1_require_open(r.store_id, r.work_date);
$q$, 1);
SELECT pg_temp.patch('public.brewsip_attendance_leave(uuid,text)', $q$  PERFORM private.v1_not_self(a.employee_id);
$q$, $q$  PERFORM private.v1_not_self(a.employee_id);
  PERFORM private.v1_require_open(a.store_id, a.work_date);
$q$, 1);
SELECT pg_temp.patch('public.brewsip_timesheet_save(uuid,text,jsonb)', $q$  FOR x IN SELECT * FROM jsonb_array_elements(_rows) LOOP
$q$, $q$  PERFORM private.v1_require_open(_store, to_date(_month || '-01', 'YYYY-MM-DD'));
  FOR x IN SELECT * FROM jsonb_array_elements(_rows) LOOP
$q$, 1);
SELECT pg_temp.patch('public.brewsip_schedule_save(uuid,date,jsonb)', $q$  DELETE FROM public.schedule_assignments a WHERE a.week_id=wid
$q$, $q$  -- 55: days of a month that is already submitted or closed stay as they are.
  PERFORM private.v1_require_open(_store, z.work_date) FROM (
    SELECT a.work_date FROM public.schedule_assignments a WHERE a.week_id=wid
      AND NOT EXISTS (SELECT 1 FROM _sch_new n WHERE n.employee_id=a.employee_id AND n.work_date=a.work_date AND n.shift_type_id=a.shift_type_id)
    UNION
    SELECT n.work_date FROM _sch_new n WHERE NOT EXISTS (SELECT 1 FROM public.schedule_assignments a
      WHERE a.week_id=wid AND n.employee_id=a.employee_id AND n.work_date=a.work_date AND n.shift_type_id=a.shift_type_id)) z;
  -- 55: a shift with a check-in cannot be removed; say which one instead of a technical error.
  SELECT e.full_name AS who, a.work_date AS d, a.shift_name AS s1, NULL::text AS s2 INTO bad
  FROM public.schedule_assignments a JOIN public.employees e ON e.id=a.employee_id
  WHERE a.week_id=wid AND EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id)
    AND NOT EXISTS (SELECT 1 FROM _sch_new n WHERE n.employee_id=a.employee_id AND n.work_date=a.work_date AND n.shift_type_id=a.shift_type_id)
  LIMIT 1;
  IF FOUND THEN RAISE EXCEPTION '% đã chấm công ca % ngày % nên không bỏ ca này được', bad.who, bad.s1, to_char(bad.d,'DD/MM'); END IF;
  DELETE FROM public.schedule_assignments a WHERE a.week_id=wid
$q$, 1);
SELECT pg_temp.patch('public.brewsip_schedule_save(uuid,date,jsonb)', $q$      WHERE a.week_id = wid
        AND NOT EXISTS (SELECT 1 FROM public.attendance_records x$q$, $q$      WHERE a.week_id = wid AND NOT private.v1_month_locked(_store, a.work_date)
        AND NOT EXISTS (SELECT 1 FROM public.attendance_records x$q$, 1);
SELECT pg_temp.patch('public.brewsip_schedule_save(uuid,date,jsonb)', $q$private.v1_works_at(e.id, _store))) THEN$q$, $q$private.v1_works_at(e.id, _store))
       -- 55: shifts already on the schedule of someone who has since left or moved may stay.
       AND NOT EXISTS (SELECT 1 FROM public.schedule_assignments k WHERE k.week_id=wid AND k.employee_id=n.employee_id AND k.work_date=n.work_date AND k.shift_type_id=n.shift_type_id)) THEN$q$, 1);
SELECT pg_temp.patch('public.brewsip_schedule_publish(uuid,date,boolean)', $q$  INSERT INTO public.schedule_weeks($q$, $q$  IF NOT _publish THEN
    PERFORM private.v1_require_open(_store, a.work_date) FROM (SELECT DISTINCT work_date FROM public.schedule_assignments
      WHERE store_id=_store AND work_date BETWEEN _week AND _week + 6) a;
  END IF;
  INSERT INTO public.schedule_weeks($q$, 1);
SELECT pg_temp.patch('public.brewsip_shift_request_decide(uuid,boolean,text)', $q$    IF q.kind = 'leave' THEN
$q$, $q$    PERFORM private.v1_require_open(a.store_id, a.work_date);
    IF q.kind = 'leave' THEN
$q$, 1);
SELECT pg_temp.patch('public.brewsip_shift_request_decide(uuid,boolean,text)', $q$      IF NOT private.v1_req_free(c.id, a.work_date$q$, $q$      IF b.id IS NOT NULL THEN PERFORM private.v1_require_open(b.store_id, b.work_date); END IF;
      IF NOT private.v1_req_free(c.id, a.work_date$q$, 1);
SELECT pg_temp.patch('public.brewsip_bonus_sheet_save(uuid,text,boolean)', $q$  c := private.v1_bonus_compute(_store, _month);
$q$, $q$  IF _submit THEN PERFORM private.v1_require_no_pending(_store, _month); END IF;
  c := private.v1_bonus_compute(_store, _month);
$q$, 1);
SELECT pg_temp.patch('private.v1_require_no_pending(uuid,text)', $q$nên chưa gửi được bảng lương: %$q$, $q$nên chưa gửi được bảng này: %$q$, 1);
SELECT pg_temp.patch('public.brewsip_bonus_sheet_reopen(uuid,text)', $q$  UPDATE public.monthly_bonus_sheets SET$q$, $q$  IF EXISTS (SELECT 1 FROM public.payroll_sheets p JOIN public.monthly_bonus_sheets b ON b.store_id=p.store_id AND b.month=p.month
             WHERE b.id=_id AND p.status IN ('submitted','approved')) THEN
    RAISE EXCEPTION 'Bảng lương tháng này đã gửi duyệt hoặc đã chốt với số thưởng cũ. Mở lại bảng lương trước.';
  END IF;
  UPDATE public.monthly_bonus_sheets SET$q$, 1);
SELECT pg_temp.patch('private.v1_guard_violation()', $q$ IF NOT private.v1_store_active(NEW.store_id) THEN RAISE EXCEPTION 'Inactive store or account'; END IF;
$q$, $q$ IF NOT private.v1_store_active(NEW.store_id) THEN RAISE EXCEPTION 'Inactive store or account'; END IF;
 -- 55: points of a month whose bonus sheet is submitted or closed no longer change.
 IF ((TG_OP='INSERT' AND NEW.status='approved') OR (TG_OP='UPDATE' AND NEW.status<>OLD.status AND 'approved' IN (NEW.status::text, OLD.status::text)))
    AND EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id=NEW.store_id AND b.month=to_char(NEW.incident_date,'YYYY-MM') AND b.status IN ('submitted','approved')) THEN
  RAISE EXCEPTION 'Bảng thưởng tháng % đã gửi duyệt hoặc đã chốt nên điểm vi phạm không đổi được. Mở lại bảng thưởng trước.', to_char(NEW.incident_date,'MM/YYYY');
 END IF;
$q$, 1);
SELECT pg_temp.patch('private.v1_guard_violation()', $q$   IF OLD.reported_by = auth.uid() AND NOT private.is_owner() THEN$q$, $q$   IF private.is_own_employee(OLD.employee_id) AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự quyết định biên bản về chính mình'; END IF;
   IF OLD.reported_by = auth.uid() AND NOT private.is_owner() THEN$q$, 1);
SELECT pg_temp.patch('public.brewsip_approval_inbox()', $q$(own OR v.reported_by IS DISTINCT FROM uid);$q$, $q$(own OR (v.reported_by IS DISTINCT FROM uid AND NOT private.is_own_employee(v.employee_id)));$q$, 1);
SELECT pg_temp.patch('public.brewsip_payroll_save(uuid,text,jsonb,boolean)', $q$  FOR c IN SELECT * FROM private.v1_payroll_compute(_store, _month) LOOP
$q$, $q$  -- 55: people who no longer have anything to be paid here leave the sheet.
  DELETE FROM public.payroll_lines l WHERE l.sheet_id=sh.id
    AND NOT EXISTS (SELECT 1 FROM private.v1_payroll_people(_store, _month) p WHERE p.employee_id=l.employee_id);
  FOR c IN SELECT * FROM private.v1_payroll_rows(_store, _month) LOOP
$q$, 1);
SELECT pg_temp.patch('public.brewsip_payroll_save(uuid,text,jsonb,boolean)', $q$bonus, advance, adjust, adjust_reason, total)
    VALUES$q$, $q$bonus, advance, adjust, adjust_reason, pay_note, total)
    VALUES$q$, 1);
SELECT pg_temp.patch('public.brewsip_payroll_save(uuid,text,jsonb,boolean)', $q$CASE WHEN adj = 0 THEN NULL ELSE why END,
$q$, $q$CASE WHEN adj = 0 THEN NULL ELSE why END, c.pay_note,
$q$, 1);
SELECT pg_temp.patch('public.brewsip_payroll_save(uuid,text,jsonb,boolean)', $q$adjust_reason=EXCLUDED.adjust_reason, total=$q$, $q$adjust_reason=EXCLUDED.adjust_reason, pay_note=EXCLUDED.pay_note, total=$q$, 1);
SELECT pg_temp.patch('public.brewsip_payroll_save(uuid,text,jsonb,boolean)', $q$  UPDATE public.payroll_sheets SET
$q$, $q$  IF _submit THEN
    SELECT string_agg(l.employee_name, ', ' ORDER BY l.employee_name) INTO why FROM public.payroll_lines l
    WHERE l.sheet_id=sh.id AND l.pay_type='none' AND l.hours + l.ot_hours > 0;
    IF why IS NOT NULL THEN RAISE EXCEPTION 'Có giờ làm nhưng chưa nhập lương: %. Nhập lương ở Nhân sự rồi gửi lại.', left(why, 400); END IF;
    SELECT string_agg(l.employee_name, ', ' ORDER BY l.employee_name) INTO why FROM public.payroll_lines l WHERE l.sheet_id=sh.id AND l.total < 0;
    IF why IS NOT NULL THEN RAISE EXCEPTION 'Thực nhận đang âm: %. Kiểm tra tiền đã ứng và khoản cộng/trừ.', left(why, 400); END IF;
  END IF;
  UPDATE public.payroll_sheets SET
$q$, 1);
SELECT pg_temp.patch('public.brewsip_payroll_month(uuid,text)', $q$'adjust_reason', NULL,
$q$, $q$'adjust_reason', NULL, 'pay_note', c.pay_note,
$q$, 1);
SELECT pg_temp.patch('public.brewsip_payroll_month(uuid,text)', $q$private.v1_payroll_compute(_store, _month) c$q$, $q$private.v1_payroll_rows(_store, _month) c$q$, 1);
SELECT pg_temp.patch('private.v1_advance_quote(uuid,uuid)', $q$  SELECT coalesce(c.hourly_rate,0), coalesce(c.base_salary,0) INTO rate, salary FROM private.v1_store_pay(_employee, _store) c;
  rate := coalesce(rate,0); salary := coalesce(salary,0);
  SELECT coalesce(sum(private.v1_att_minutes(r)),0), coalesce(sum(private.v1_att_ot(r)),0) INTO mins, ot
  FROM public.attendance_records r WHERE r.employee_id=_employee AND r.store_id=_store AND r.work_date BETWEEN d0 AND today AND r.check_in_at IS NOT NULL;
  earned := round(salary * extract(day FROM today) / dim) + round(mins / 60.0 * rate) + round(ot / 60.0 * rate * st.ot_multiplier);
$q$, $q$  -- 55: same calculation as Bảng lương and "Lương của bạn".
  SELECT c.hours * 60, c.base_earned + c.hour_pay + round(c.ot_base * st.ot_multiplier) INTO mins, earned
  FROM private.v1_pay_calc(_employee, _store, d0, today) c;
$q$, 1);
SELECT pg_temp.patch('public.brewsip_set_compensation(uuid,numeric,numeric,date,text)', $q$_effective > current_date + 366$q$, $q$_effective > private.v1_now_vn()::date + 366$q$, 1);
SELECT pg_temp.patch('public.brewsip_set_compensation(uuid,numeric,numeric,date,text)', $q$coalesce(_effective, current_date)::text$q$, $q$coalesce(_effective, private.v1_now_vn()::date)::text$q$, 1);
SELECT pg_temp.patch('private.v1_comp_history()', $q$'')::date, current_date)$q$, $q$'')::date, private.v1_now_vn()::date)$q$, 1);
SELECT pg_temp.patch('public.brewsip_decide_raise(uuid,text,text,date)', $q$coalesce(_effective, current_date)::text$q$, $q$coalesce(_effective, private.v1_now_vn()::date)::text$q$, 1);
SELECT pg_temp.patch('public.brewsip_decide_raise(uuid,text,text,date)', $q$coalesce(_effective, current_date) END$q$, $q$coalesce(_effective, private.v1_now_vn()::date) END$q$, 1);
SELECT pg_temp.patch('public.brewsip_decide_raise(uuid,text,text,date)', $q$    PERFORM set_config('brewsip.comp_source', 'raise', true);
$q$, $q$    -- 55: the amounts were proposed against an older salary.
    IF EXISTS (SELECT 1 FROM public.employee_compensation c WHERE c.employee_id=p.employee_id
               AND (coalesce(c.base_salary,0), coalesce(c.hourly_rate,0)) IS DISTINCT FROM (coalesce(p.current_base_salary,0), coalesce(p.current_hourly_rate,0))) THEN
      RAISE EXCEPTION 'Lương của người này đã đổi sau khi đề xuất được gửi. Yêu cầu chỉnh sửa hoặc từ chối, rồi đề xuất lại theo mức lương mới.';
    END IF;
    PERFORM set_config('brewsip.comp_source', 'raise', true);
$q$, 1);
SELECT pg_temp.patch('private.v1_raise_facts(uuid)', $q$current_date$q$, $q$private.v1_now_vn()::date$q$, 4);
SELECT pg_temp.patch('private.v1_att_punch(text,text,text,boolean)', $q$  -- Back-to-back shifts (39):$q$, $q$  -- 55: two taps at once wait for each other, so only one punch stays open.
  PERFORM pg_advisory_xact_lock(hashtextextended('punch:' || me, 0));
  -- Back-to-back shifts (39):$q$, 1);
SELECT pg_temp.patch('public.brewsip_attendance_punch(text,text)', $q$NULL, false)$q$, $q$NULL, true)$q$, 1);
SELECT pg_temp.patch('public.brewsip_advance_cancel(uuid)', $q$BEGIN
$q$, $q$BEGIN
  IF NOT private.is_active_user() THEN RAISE EXCEPTION 'Tài khoản đã bị khóa' USING ERRCODE='42501'; END IF;
$q$, 1);
SELECT pg_temp.patch('public.brewsip_shift_request_cancel(uuid)', $q$BEGIN
$q$, $q$BEGIN
  IF NOT private.is_active_user() THEN RAISE EXCEPTION 'Tài khoản đã bị khóa' USING ERRCODE='42501'; END IF;
$q$, 1);
SELECT pg_temp.patch('private.is_active_user()', $q$WHERE id = auth.uid() AND is_active = true
  );$q$, $q$WHERE id = auth.uid() AND is_active = true
  ) AND NOT EXISTS (
    -- 55: a login locked on resignation stops at once, not when its session expires.
    SELECT 1 FROM auth.users u WHERE u.id = auth.uid() AND u.banned_until > now()
  );$q$, 1);
SELECT pg_temp.patch('private.can_view_compensation(uuid)', $q$(usa.role = 'manager' AND usa.can_view_compensation)$q$, $q$(usa.role = 'manager' AND usa.can_view_compensation AND private.v1_user_top_rank(e.user_id) <= 30)$q$, 1);
SELECT pg_temp.patch('private.v1_pay_visible_at(uuid,uuid)', $q$(private.v1_pay_admin(_store) OR private.v1_pay_approver(_store))$q$, $q$(private.v1_pay_approver(_store) OR (private.v1_pay_admin(_store) AND (private.v1_my_rank(_store) > 30
      OR (SELECT private.v1_user_top_rank(e.user_id) FROM public.employees e WHERE e.id=_employee) <= 30)))$q$, 1);

CREATE OR REPLACE FUNCTION public.brewsip_my_pay_month(_month text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE me public.employees; st public.payroll_settings; today date := private.v1_now_vn()::date;
  d0 date; d1 date; upto date; dim int;
BEGIN
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  IF NOT private.is_active_user() THEN RETURN '[]'::jsonb; END IF;
  SELECT * INTO me FROM public.employees WHERE user_id = auth.uid() LIMIT 1;
  IF me.id IS NULL THEN RETURN '[]'::jsonb; END IF;
  d0 := to_date(_month || '-01', 'YYYY-MM-DD'); d1 := (d0 + interval '1 month')::date - 1;
  IF d0 > today THEN RETURN '[]'::jsonb; END IF;
  upto := least(d1, today); dim := d1 - d0 + 1;
  SELECT * INTO st FROM public.payroll_settings LIMIT 1;
  -- 55: same calculation as Bảng lương, up to today.
  RETURN coalesce((
    SELECT jsonb_agg(jsonb_build_object(
        'store_id', s.id, 'store_name', s.store_name, 'home', s.id = me.store_id,
        'position', private.v1_position_at(me.id, s.id),
        'base_salary', p.salary, 'hourly_rate', p.rate, 'up_to', upto, 'days', p.base_days, 'days_in_month', dim,
        'base_earned', p.base_earned, 'hours', p.hours, 'hour_pay', p.hour_pay,
        'ot_hours', p.ot_hours, 'ot_pay', round(p.ot_base * st.ot_multiplier),
        'earned', p.base_earned + p.hour_pay + round(p.ot_base * st.ot_multiplier), 'pay_note', p.pay_note,
        'advance', (SELECT coalesce(sum(v.amount), 0) FROM public.salary_advances v
                    WHERE v.employee_id = me.id AND v.store_id = s.id AND v.month = _month AND v.status = 'approved'))
      ORDER BY (s.id = me.store_id) DESC, s.store_name)
    FROM public.stores s CROSS JOIN LATERAL private.v1_pay_calc(me.id, s.id, d0, upto) p
    WHERE (s.id = me.store_id OR private.v1_works_at(me.id, s.id)
        OR EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.employee_id = me.id AND r.store_id = s.id AND r.work_date BETWEEN d0 AND upto)
        OR EXISTS (SELECT 1 FROM private.employee_home_history h WHERE h.employee_id = me.id AND h.old_store_id = s.id AND h.from_date > d0))
      AND (p.salary > 0 OR p.rate > 0 OR p.base_earned > 0 OR p.hours > 0)
      AND (s.id = me.store_id OR private.v1_works_at(me.id, s.id) OR p.base_earned > 0 OR p.hours > 0)
  ), '[]'::jsonb);
END
$function$;

-- ---------------------------------------------------------------- 7. grants
REVOKE ALL ON FUNCTION private.v1_home_history(),
  private.v1_link_pay_history(),
  private.v1_pay_segments(uuid,uuid),
  private.v1_pay_days(uuid,uuid,date,date),
  private.v1_money(numeric),
  private.v1_pay_calc(uuid,uuid,date,date),
  private.v1_payroll_people(uuid,text),
  private.v1_payroll_rows(uuid,text),
  private.v1_month_locked(uuid,date),
  private.v1_require_open(uuid,date),
  private.v1_att_remark(uuid,timestamptz,timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.brewsip_schedule_save_checked(uuid,date,jsonb,timestamptz),
  public.brewsip_store_link_save_from(uuid,uuid,text,numeric,numeric,boolean,text,date),
  public.brewsip_attendance_range(uuid,date,date),
  public.brewsip_admin_audit_changes(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_schedule_save_checked(uuid,date,jsonb,timestamptz),
  public.brewsip_store_link_save_from(uuid,uuid,text,numeric,numeric,boolean,text,date),
  public.brewsip_attendance_range(uuid,date,date),
  public.brewsip_admin_audit_changes(uuid) TO authenticated;
COMMIT;
