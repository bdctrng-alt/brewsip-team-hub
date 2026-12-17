-- V1 DRAFT 16b — CA XẾP THÊM NGOÀI ĐĂNG KÝ (Owner 2026-12-17). Staging delta after 16.
-- (The same changes are already folded into 16-shift-schedule.draft.sql for a fresh database,
--  so Production runs 16 only.)
-- Owner rules: registering shifts = "free during those hours"; a manager may assign any shift
-- the registered hours cover (Sáng + Chiều → Full sáng). A manager may also assign a shift the
-- person did not register for: that assignment is marked "extra", the person is told in the app
-- once the week is published, and the manager sees whether they have seen it.
-- Only adds 2 columns + 2 functions and replaces 3 functions from 16. No existing data changes
-- other than filling the new column for schedules already saved.
BEGIN;
DO $$ BEGIN
  IF to_regclass('public.schedule_assignments') IS NULL THEN RAISE EXCEPTION '16 is required before 16b'; END IF;
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='schedule_assignments' AND column_name='extra') THEN
    RAISE EXCEPTION '16b already applied'; END IF;
END $$;

ALTER TABLE public.schedule_assignments
  ADD COLUMN extra boolean NOT NULL DEFAULT false,   -- outside the hours the person registered
  ADD COLUMN seen_at timestamptz;                    -- when the person confirmed they saw it

-- Do the shifts this person registered that day cover the whole time from _start to _end?
CREATE FUNCTION private.v1_reg_covers(_emp uuid, _date date, _start time, _end time) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE reach time := _start; r record;
BEGIN
  FOR r IN SELECT t.start_time, t.end_time FROM public.shift_registrations g
           JOIN public.shift_types t ON t.id = g.shift_type_id
           WHERE g.employee_id = _emp AND g.work_date = _date ORDER BY t.start_time LOOP
    EXIT WHEN r.start_time > reach;
    IF r.end_time > reach THEN reach := r.end_time; END IF;
    IF reach >= _end THEN RETURN true; END IF;
  END LOOP;
  RETURN reach >= _end;
END $$;

-- Recompute "extra" for a week; a newly extra shift needs to be seen again.
CREATE FUNCTION private.v1_mark_extra(_week_id uuid) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$
  UPDATE public.schedule_assignments a SET
    extra = x.ex,
    seen_at = CASE WHEN x.ex AND NOT a.extra THEN NULL ELSE a.seen_at END
  FROM (SELECT id, NOT private.v1_reg_covers(employee_id, work_date, start_time, end_time) AS ex
        FROM public.schedule_assignments WHERE week_id = _week_id) x
  WHERE a.id = x.id AND a.extra IS DISTINCT FROM x.ex
$$;

-- Replaced from 16: week view and my shifts return id/extra/seen; saving a schedule marks extras.
CREATE OR REPLACE FUNCTION public.brewsip_schedule_week(_store uuid, _week date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE adm boolean; me uuid; w public.schedule_weeks; show boolean;
BEGIN
  PERFORM private.v1_check_week(_week);
  IF NOT (private.is_active_user() AND (private.is_owner() OR private.has_store_access(_store))) THEN
    RAISE EXCEPTION 'Không có quyền xem lịch cửa hàng này' USING ERRCODE='42501';
  END IF;
  adm := private.v1_sched_admin(_store);
  me := private.v1_my_employee(_store);
  SELECT * INTO w FROM public.schedule_weeks WHERE store_id=_store AND week_start=_week;
  show := adm OR w.status = 'published';
  RETURN jsonb_build_object(
    'week_start', _week,
    'deadline', private.v1_reg_deadline(_week),
    'registration_open', now() <= private.v1_reg_deadline(_week),
    'can_manage', adm,
    'my_employee_id', me,
    'status', coalesce(w.status, 'draft'),
    'published_at', w.published_at,
    'updated_at', w.updated_at,
    'shift_types', public.brewsip_shift_types(_store),
    'employees', CASE WHEN adm THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'name',e.full_name,'code',e.employee_code,
        'position',e.position) ORDER BY e.full_name) FROM public.employees e WHERE e.store_id=_store AND e.status='active'), '[]'::jsonb)
      WHEN show THEN coalesce((SELECT jsonb_agg(DISTINCT jsonb_build_object('id',e.id,'name',e.full_name,'code',e.employee_code,'position',e.position))
        FROM public.schedule_assignments a JOIN public.employees e ON e.id=a.employee_id WHERE a.week_id=w.id), '[]'::jsonb)
      ELSE '[]'::jsonb END,
    'registrations', coalesce((SELECT jsonb_agg(jsonb_build_object('employee_id',r.employee_id,'date',r.work_date,'shift_type_id',r.shift_type_id))
        FROM public.shift_registrations r WHERE r.store_id=_store AND r.work_date BETWEEN _week AND _week+6
          AND (adm OR r.employee_id = me)), '[]'::jsonb),
    'assignments', CASE WHEN show THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'employee_id',a.employee_id,'date',a.work_date,
        'shift_type_id',a.shift_type_id,'shift_name',a.shift_name,'start',to_char(a.start_time,'HH24:MI'),'end',to_char(a.end_time,'HH24:MI'),
        'extra',a.extra,'seen',a.seen_at IS NOT NULL))
        FROM public.schedule_assignments a WHERE a.week_id=w.id), '[]'::jsonb) ELSE '[]'::jsonb END
  );
END $$;
CREATE OR REPLACE FUNCTION public.brewsip_schedule_save(_store uuid, _week date, _items jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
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
       WHERE e.id=n.employee_id AND e.store_id=_store AND e.status='active')) THEN
    RAISE EXCEPTION 'Có người không thuộc cửa hàng này hoặc đã nghỉ việc';
  END IF;
  -- A retired shift may stay where it already was, but cannot be newly used.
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

  -- Same person, same day, overlapping times (any store) → refuse the whole save.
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
  PERFORM private.v1_mark_extra(wid);
END $$;
CREATE OR REPLACE FUNCTION public.brewsip_my_shifts(_from date, _to date) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',a.id,'date',a.work_date,'store_id',a.store_id,'store_name',s.store_name,
    'shift_name',a.shift_name,'start',to_char(a.start_time,'HH24:MI'),'end',to_char(a.end_time,'HH24:MI'),
    'extra',a.extra,'seen',a.seen_at IS NOT NULL)
    ORDER BY a.work_date, a.start_time), '[]'::jsonb)
  FROM public.schedule_assignments a
  JOIN public.schedule_weeks w ON w.id=a.week_id AND w.status='published'
  JOIN public.employees e ON e.id=a.employee_id AND e.user_id=auth.uid()
  JOIN public.stores s ON s.id=a.store_id
  WHERE private.is_active_user() AND a.work_date BETWEEN _from AND least(_to, _from + 62)
$$;
-- The person confirms they saw shifts they were assigned outside their registration.
CREATE FUNCTION public.brewsip_shift_seen(_ids uuid[]) RETURNS int
LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$
  WITH u AS (
    UPDATE public.schedule_assignments a SET seen_at = now()
    FROM public.employees e, public.schedule_weeks w
    WHERE a.id = ANY(_ids) AND a.extra AND a.seen_at IS NULL AND e.id = a.employee_id AND e.user_id = auth.uid()
      AND w.id = a.week_id AND w.status = 'published' AND private.is_active_user()
    RETURNING 1)
  SELECT count(*)::int FROM u
$$;

-- Fill the new column for schedules saved before 16b.
DO $$ DECLARE w uuid; BEGIN
  FOR w IN SELECT id FROM public.schedule_weeks LOOP PERFORM private.v1_mark_extra(w); END LOOP;
END $$;

REVOKE ALL ON FUNCTION private.v1_reg_covers(uuid,date,time,time), private.v1_mark_extra(uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.brewsip_shift_seen(uuid[]) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_shift_seen(uuid[]) TO authenticated;
COMMIT;
