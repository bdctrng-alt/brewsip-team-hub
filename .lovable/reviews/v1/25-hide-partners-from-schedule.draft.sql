-- 25: Lịch làm hides Owner / Partner / Operating Partner (Owner request 2026-12-18). Quản lý stays.
-- Only brewsip_schedule_week changes (employees list for managers, used by Xếp lịch + Đăng ký ca).
-- No table, RLS or permission change. Rollback: 25-hide-partners-from-schedule.rollback.draft.sql (= SQL 24 body).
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
        'position',e.position) ORDER BY e.full_name) FROM public.employees e WHERE e.store_id=_store AND e.status='active'
          -- Owner 2026-12-18: Owner / Partner / Operating Partner do not work shifts, so they get no row
          -- (account role rank >= 40, or position "Partner"/"Operating Partner" on a record without such a
          -- role). Quản lý stays. Anyone already scheduled this week stays listed so their shifts still show.
          AND ((private.v1_employee_rank(e.id) < 40 AND coalesce(e.position,'') NOT IN ('Partner','Operating Partner'))
               OR EXISTS (SELECT 1 FROM public.schedule_assignments a WHERE a.week_id=w.id AND a.employee_id=e.id))), '[]'::jsonb)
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

