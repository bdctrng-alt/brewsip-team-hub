-- Rollback of 59: the three functions as they were after 58. Shifts and punches already split stay as they are.
BEGIN;
CREATE OR REPLACE FUNCTION private.v1_payroll_rows(_store uuid, _month text)
 RETURNS TABLE(employee_id uuid, employee_name text, pay_type text, hourly_rate numeric, base_salary numeric, hours numeric, ot_hours numeric, base_pay numeric, ot_pay numeric, meal_count integer, meal_pay numeric, bonus numeric, advance numeric, pay_note text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  WITH st AS (SELECT * FROM public.payroll_settings LIMIT 1),
  d AS (SELECT to_date(_month || '-01','YYYY-MM-DD') AS d0, (to_date(_month || '-01','YYYY-MM-DD') + interval '1 month')::date - 1 AS d1),
  blk AS (
    -- Meal allowance (40, 56): time worked in published shifts, joined into blocks of back-to-back shifts
    -- (next start at most 15 min after the previous end). Each full meal_min_hours of a block = 1 meal.
    SELECT g.employee_id, sum(g.mins) AS mins FROM (
      SELECT s.employee_id, s.work_date, s.mins,
        sum(s.brk) OVER (PARTITION BY s.employee_id, s.work_date ORDER BY s.start_time) AS grp
      FROM (
        SELECT z.employee_id, z.work_date, z.t0 AS start_time, extract(epoch FROM z.t1 - z.t0) / 60.0 AS mins,
          CASE WHEN z.t0 <= lag(z.t1) OVER w + interval '15 minutes' THEN 0 ELSE 1 END AS brk
        FROM (
          -- 56: real Vào/Ra inside the shift; up to 10 minutes late or early counts as the full shift.
          SELECT a.employee_id, a.work_date,
            CASE WHEN r.t_in <= g.s0 + interval '10 minutes' THEN g.s0 ELSE r.t_in END AS t0,
            CASE WHEN r.t_out >= g.s1 - interval '10 minutes' THEN g.s1 ELSE r.t_out END AS t1
          FROM public.schedule_assignments a JOIN public.schedule_weeks wk ON wk.id=a.week_id AND wk.status='published' CROSS JOIN d
          CROSS JOIN LATERAL (SELECT private.v1_vn_ts(a.work_date, a.start_time) AS s0, private.v1_vn_ts(a.work_date, a.end_time) AS s1) g
          CROSS JOIN LATERAL (SELECT min(x.check_in_at) AS t_in, max(x.check_out_at) AS t_out FROM public.attendance_records x
            WHERE x.assignment_id=a.id AND x.check_in_at IS NOT NULL AND x.check_out_at IS NOT NULL) r
          WHERE a.store_id=_store AND a.work_date BETWEEN d.d0 AND d.d1 AND r.t_in IS NOT NULL) z
        WHERE z.t1 > z.t0
        WINDOW w AS (PARTITION BY z.employee_id, z.work_date ORDER BY z.t0)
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
$function$
;
CREATE OR REPLACE FUNCTION public.brewsip_attendance_day(_store uuid, _date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF NOT private.v1_sched_admin(_store) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên xem được chấm công' USING ERRCODE='42501'; END IF;
  PERFORM private.v1_att_roll(s.employee_id)
  FROM (SELECT DISTINCT r.employee_id FROM public.attendance_records r
        WHERE r.store_id=_store AND r.check_in_at IS NOT NULL AND r.check_out_at IS NULL
          AND r.work_date >= private.v1_now_vn()::date - 1) s;
  RETURN jsonb_build_object(
    'date', _date,
    'shifts', coalesce((SELECT jsonb_agg(jsonb_build_object('assignment_id',a.id,'employee_id',a.employee_id,'name',e.full_name,
        'shift_name',a.shift_name,'start',to_char(a.start_time,'HH24:MI'),'end',to_char(a.end_time,'HH24:MI'),
        'started', now() >= private.v1_vn_ts(a.work_date, a.start_time),
        'ended', now() >= private.v1_vn_ts(a.work_date, a.end_time),
        'leave_reason', a.leave_reason,
        'record', (SELECT private.v1_att_json(r) FROM public.attendance_records r WHERE r.assignment_id=a.id))
        ORDER BY a.start_time, e.full_name)
      FROM public.schedule_assignments a JOIN public.employees e ON e.id=a.employee_id
      WHERE a.store_id=_store AND a.work_date=_date), '[]'::jsonb),
    'unscheduled', coalesce((SELECT jsonb_agg(private.v1_att_json(r) || jsonb_build_object('name', e.full_name) ORDER BY r.check_in_at)
      FROM public.attendance_records r JOIN public.employees e ON e.id=r.employee_id
      WHERE r.store_id=_store AND r.work_date=_date AND r.assignment_id IS NULL), '[]'::jsonb),
    'employees', coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'name',e.full_name) ORDER BY e.full_name)
      FROM public.employees e WHERE private.v1_works_at(e.id, _store)), '[]'::jsonb));
END $function$
;
CREATE OR REPLACE FUNCTION public.brewsip_schedule_save(_store uuid, _week date, _items jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE wid uuid; x jsonb; bad record;
BEGIN
  PERFORM private.v1_check_week(_week);
  IF NOT private.v1_sched_admin(_store) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được xếp lịch' USING ERRCODE='42501';
  END IF;
  IF jsonb_typeof(coalesce(_items,'[]'::jsonb)) <> 'array' OR jsonb_array_length(coalesce(_items,'[]'::jsonb)) > 1000 THEN
    RAISE EXCEPTION 'Lịch không hợp lệ';
  END IF;
  INSERT INTO public.schedule_weeks(store_id, week_start, updated_by) VALUES (_store, _week, auth.uid())
  ON CONFLICT (store_id, week_start) DO UPDATE SET updated_by=auth.uid(), updated_at=now()
  RETURNING id INTO wid;
  CREATE TEMP TABLE IF NOT EXISTS _sch_new(employee_id uuid, work_date date, shift_type_id uuid) ON COMMIT DROP;
  TRUNCATE _sch_new;
  FOR x IN SELECT * FROM jsonb_array_elements(coalesce(_items,'[]'::jsonb)) LOOP
    INSERT INTO _sch_new VALUES ((x->>'employee_id')::uuid, (x->>'date')::date, (x->>'shift_type_id')::uuid);
  END LOOP;
  IF EXISTS (SELECT 1 FROM _sch_new WHERE work_date NOT BETWEEN _week AND _week+6) THEN
    RAISE EXCEPTION 'Ngày không thuộc tuần này';
  END IF;
  IF EXISTS (SELECT 1 FROM _sch_new n WHERE NOT EXISTS (SELECT 1 FROM public.employees e
       WHERE e.id=n.employee_id AND private.v1_works_at(e.id, _store))
       -- 55: shifts already on the schedule of someone who has since left or moved may stay.
       AND NOT EXISTS (SELECT 1 FROM public.schedule_assignments k WHERE k.week_id=wid AND k.employee_id=n.employee_id AND k.work_date=n.work_date AND k.shift_type_id=n.shift_type_id)) THEN
    RAISE EXCEPTION 'Có người không thuộc cửa hàng này hoặc đã nghỉ việc';
  END IF;
  IF EXISTS (SELECT 1 FROM _sch_new n LEFT JOIN public.shift_types t ON t.id=n.shift_type_id AND t.store_id=_store
       WHERE t.id IS NULL OR (NOT t.is_active AND NOT EXISTS (SELECT 1 FROM public.schedule_assignments a
         WHERE a.week_id=wid AND a.employee_id=n.employee_id AND a.work_date=n.work_date AND a.shift_type_id=n.shift_type_id))) THEN
    RAISE EXCEPTION 'Có ca không còn dùng ở cửa hàng này';
  END IF;
  -- 55: days of a month that is already submitted or closed stay as they are.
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
    AND NOT EXISTS (SELECT 1 FROM _sch_new n WHERE n.employee_id=a.employee_id AND n.work_date=a.work_date AND n.shift_type_id=a.shift_type_id);
  INSERT INTO public.schedule_assignments(week_id, store_id, employee_id, work_date, shift_type_id, shift_name, start_time, end_time, assigned_by)
  SELECT DISTINCT wid, _store, n.employee_id, n.work_date, t.id, t.name, t.start_time, t.end_time, auth.uid()
  FROM _sch_new n JOIN public.shift_types t ON t.id=n.shift_type_id
  ON CONFLICT (employee_id, work_date, shift_type_id) DO NOTHING;
  SELECT e.full_name AS who, a.work_date AS d, a.shift_name AS s1, b.shift_name AS s2 INTO bad
  FROM public.schedule_assignments a
  JOIN public.schedule_assignments b ON b.employee_id=a.employee_id AND b.work_date=a.work_date AND b.id<>a.id
    AND a.start_time < b.end_time AND b.start_time < a.end_time AND a.id < b.id
  JOIN public.employees e ON e.id=a.employee_id
  WHERE a.work_date BETWEEN _week AND _week+6 AND (a.week_id=wid OR b.week_id=wid)
  LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION '% bị xếp 2 ca trùng giờ ngày %: % và %', bad.who, to_char(bad.d,'DD/MM'), bad.s1, bad.s2;
  END IF;
  -- SQL 28 (Owner 2026-12-19): a check-in made with no shift ("ngoài lịch") is attached to a shift the manager
  -- now schedules for that person on that day, when their times overlap, so the hours count. One record per
  -- shift and one shift per record (earliest check-in / earliest shift). Records already on a shift never move.
  UPDATE public.attendance_records r
     SET assignment_id = m.aid, shift_name = m.sname, sched_start = m.st, sched_end = m.en,
         updated_by = auth.uid(), updated_at = now()
  FROM (
    SELECT DISTINCT ON (c.aid) c.*
    FROM (
      SELECT DISTINCT ON (r2.id) r2.id AS rid, a.id AS aid, a.shift_name AS sname, a.start_time AS st, a.end_time AS en,
             r2.check_in_at AS cin
      FROM public.schedule_assignments a
      JOIN public.attendance_records r2
        ON r2.employee_id = a.employee_id AND r2.work_date = a.work_date AND r2.store_id = a.store_id
       AND r2.assignment_id IS NULL AND r2.check_in_at IS NOT NULL
       AND r2.check_in_at < private.v1_vn_ts(a.work_date, a.end_time)
       AND coalesce(r2.check_out_at, now()) > private.v1_vn_ts(a.work_date, a.start_time)
      WHERE a.week_id = wid AND NOT private.v1_month_locked(_store, a.work_date)
        AND NOT EXISTS (SELECT 1 FROM public.attendance_records x WHERE x.assignment_id = a.id)
      ORDER BY r2.id, a.start_time
    ) c
    ORDER BY c.aid, c.cin
  ) m
  WHERE r.id = m.rid;
  PERFORM private.v1_mark_extra(wid);
END $function$
;
DROP FUNCTION private.v1_meal_blocks(uuid, date, date, uuid);
NOTIFY pgrst, 'reload schema';
COMMIT;
