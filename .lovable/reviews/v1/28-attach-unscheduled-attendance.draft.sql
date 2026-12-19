-- 28: Attach "ngoài lịch" check-ins to a shift scheduled afterwards (Owner decision 2026-12-19, "Có, tự gắn vào ca").
-- Case: staff scanned the QR (or a manager entered the check-in) on a day with no shift for them, so the time was
-- "Chấm công ngoài lịch" and paid 0. When a manager then adds a shift for that person/day in Xếp lịch and saves,
-- the overlapping check-in is attached to that shift (assignment + shift name/times snapshot), exactly like a scan
-- made during the shift. Only brewsip_schedule_save changes (live body + the UPDATE before v1_mark_extra).
-- No table, RLS or permission change; audit trigger on attendance_records logs the change.
-- Rollback: 28-attach-unscheduled-attendance.rollback.draft.sql (= live body before 28).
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
       WHERE e.id=n.employee_id AND private.v1_works_at(e.id, _store))) THEN
    RAISE EXCEPTION 'Có người không thuộc cửa hàng này hoặc đã nghỉ việc';
  END IF;
  IF EXISTS (SELECT 1 FROM _sch_new n LEFT JOIN public.shift_types t ON t.id=n.shift_type_id AND t.store_id=_store
       WHERE t.id IS NULL OR (NOT t.is_active AND NOT EXISTS (SELECT 1 FROM public.schedule_assignments a
         WHERE a.week_id=wid AND a.employee_id=n.employee_id AND a.work_date=n.work_date AND a.shift_type_id=n.shift_type_id))) THEN
    RAISE EXCEPTION 'Có ca không còn dùng ở cửa hàng này';
  END IF;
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
      WHERE a.week_id = wid
        AND NOT EXISTS (SELECT 1 FROM public.attendance_records x WHERE x.assignment_id = a.id)
      ORDER BY r2.id, a.start_time
    ) c
    ORDER BY c.aid, c.cin
  ) m
  WHERE r.id = m.rid;
  PERFORM private.v1_mark_extra(wid);
END $function$;
