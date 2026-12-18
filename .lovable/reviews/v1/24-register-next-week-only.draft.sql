-- 24 — Nhân viên chỉ đăng ký được ca cho TUẦN SAU (Owner 2026-12-18, bug on Production).
-- Before: staff could register up to 5 weeks ahead. Rule (Owner 2026-12-17): staff register for
-- next week until 23:59 Friday; after that only Quản lý trở lên change it. So a staff member may
-- only register for the week that starts next Monday (Hà Nội time), and only until that Friday
-- deadline. On Saturday/Sunday nothing is open; the following week opens on Monday.
-- Quản lý trở lên are unchanged (any week, any time). Only two functions change; no tables.
BEGIN;
DO $$ BEGIN
  IF to_regprocedure('public.brewsip_registration_save(uuid,date,uuid,jsonb)') IS NULL THEN RAISE EXCEPTION 'V1 16 is required before 24'; END IF;
  IF to_regprocedure('private.v1_now_vn()') IS NULL THEN RAISE EXCEPTION 'V1 17 is required before 24'; END IF;
END $$;

-- Monday of next week, Hà Nội calendar.
CREATE FUNCTION private.v1_next_week() RETURNS date LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT (date_trunc('week', private.v1_now_vn())::date + 7)
$$;
REVOKE ALL ON FUNCTION private.v1_next_week() FROM PUBLIC, anon, authenticated, service_role;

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
    'registration_open', _week = private.v1_next_week() AND now() <= private.v1_reg_deadline(_week),
    'next_week', private.v1_next_week(),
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

CREATE OR REPLACE FUNCTION public.brewsip_registration_save(_store uuid, _week date, _employee uuid, _items jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE adm boolean; me uuid; emp uuid; x jsonb; d date; st uuid;
BEGIN
  PERFORM private.v1_check_week(_week);
  adm := private.v1_sched_admin(_store);
  me := private.v1_my_employee(_store);
  emp := coalesce(_employee, me);
  IF emp IS NULL THEN RAISE EXCEPTION 'Tài khoản chưa gắn với hồ sơ nhân viên ở cửa hàng này'; END IF;
  IF NOT adm THEN
    IF emp IS DISTINCT FROM me OR NOT private.v1_store_active(_store) THEN
      RAISE EXCEPTION 'Chỉ được đăng ký ca cho chính mình' USING ERRCODE='42501';
    END IF;
    IF _week > private.v1_next_week() THEN
      RAISE EXCEPTION 'Chỉ đăng ký được ca cho tuần sau (tuần bắt đầu %). Tuần này chưa mở đăng ký.', to_char(private.v1_next_week(),'DD/MM');
    END IF;
    IF _week < private.v1_next_week() OR now() > private.v1_reg_deadline(_week) THEN
      RAISE EXCEPTION 'Đã hết hạn đăng ký ca tuần này (23:59 thứ Sáu). Nhờ Quản lý sửa giúp.';
    END IF;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id=emp AND e.store_id=_store AND e.status='active') THEN
    RAISE EXCEPTION 'Nhân viên không thuộc cửa hàng này';
  END IF;
  IF jsonb_typeof(coalesce(_items,'[]'::jsonb)) <> 'array' OR jsonb_array_length(coalesce(_items,'[]'::jsonb)) > 100 THEN
    RAISE EXCEPTION 'Danh sách ca không hợp lệ';
  END IF;
  CREATE TEMP TABLE IF NOT EXISTS _reg_new(work_date date, shift_type_id uuid) ON COMMIT DROP;
  TRUNCATE _reg_new;
  FOR x IN SELECT * FROM jsonb_array_elements(coalesce(_items,'[]'::jsonb)) LOOP
    d := (x->>'date')::date; st := (x->>'shift_type_id')::uuid;
    IF d NOT BETWEEN _week AND _week + 6 THEN RAISE EXCEPTION 'Ngày không thuộc tuần này'; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.shift_types t WHERE t.id=st AND t.store_id=_store AND t.is_active) THEN
      RAISE EXCEPTION 'Ca không có ở cửa hàng này';
    END IF;
    INSERT INTO _reg_new VALUES (d, st);
  END LOOP;
  DELETE FROM public.shift_registrations r WHERE r.employee_id=emp AND r.store_id=_store AND r.work_date BETWEEN _week AND _week+6
    AND NOT EXISTS (SELECT 1 FROM _reg_new n WHERE n.work_date=r.work_date AND n.shift_type_id=r.shift_type_id);
  INSERT INTO public.shift_registrations(store_id, employee_id, work_date, shift_type_id, created_by)
  SELECT DISTINCT _store, emp, n.work_date, n.shift_type_id, auth.uid() FROM _reg_new n
  ON CONFLICT (employee_id, work_date, shift_type_id) DO NOTHING;
END $$;
COMMIT;
