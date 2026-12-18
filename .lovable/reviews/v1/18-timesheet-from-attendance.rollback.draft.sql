-- Rollback of 18 → state after 17. Drops the new functions/trigger and columns
-- (OT minutes, approved-leave marks are lost; take a backup first).
DROP TRIGGER IF EXISTS v1_on_shift ON public.checklist_item_responses;
DROP FUNCTION IF EXISTS public.brewsip_on_shift(uuid);
DROP FUNCTION IF EXISTS private.v1_checklist_on_shift_guard();
DROP FUNCTION IF EXISTS private.v1_on_shift(uuid);
DROP FUNCTION IF EXISTS public.brewsip_timesheet_from_attendance(uuid,text);
DROP FUNCTION IF EXISTS public.brewsip_attendance_leave(uuid,text);
DROP FUNCTION IF EXISTS public.brewsip_attendance_ot(uuid,int,text);

CREATE OR REPLACE FUNCTION private.v1_att_json(r public.attendance_records) RETURNS jsonb
LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT jsonb_build_object('id', r.id, 'employee_id', r.employee_id, 'date', r.work_date, 'assignment_id', r.assignment_id,
    'shift_name', r.shift_name, 'start', to_char(r.sched_start,'HH24:MI'), 'end', to_char(r.sched_end,'HH24:MI'),
    'check_in', r.check_in_at, 'check_out', r.check_out_at, 'in_source', r.in_source, 'out_source', r.out_source,
    'late_minutes', private.v1_att_late(r),
    'late', private.v1_att_late(r) > 10,
    'paid_minutes', private.v1_att_minutes(r),
    'forgot_out', r.check_out_at IS NULL AND r.sched_end IS NOT NULL AND now() > private.v1_vn_ts(r.work_date, r.sched_end),
    'corrections', coalesce((SELECT jsonb_agg(jsonb_build_object('old_in',c.old_in,'old_out',c.old_out,'new_in',c.new_in,'new_out',c.new_out,
        'reason',c.reason,'by',c.corrected_by,'at',c.corrected_at) ORDER BY c.corrected_at)
        FROM public.attendance_corrections c WHERE c.record_id = r.id), '[]'::jsonb))
$$;

CREATE OR REPLACE FUNCTION public.brewsip_attendance_day(_store uuid, _date date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF NOT private.v1_sched_admin(_store) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên xem được chấm công' USING ERRCODE='42501'; END IF;
  RETURN jsonb_build_object(
    'date', _date,
    'shifts', coalesce((SELECT jsonb_agg(jsonb_build_object('assignment_id',a.id,'employee_id',a.employee_id,'name',e.full_name,
        'shift_name',a.shift_name,'start',to_char(a.start_time,'HH24:MI'),'end',to_char(a.end_time,'HH24:MI'),
        'started', now() >= private.v1_vn_ts(a.work_date, a.start_time),
        'ended', now() >= private.v1_vn_ts(a.work_date, a.end_time),
        'record', (SELECT private.v1_att_json(r) FROM public.attendance_records r WHERE r.assignment_id=a.id))
        ORDER BY a.start_time, e.full_name)
      FROM public.schedule_assignments a JOIN public.employees e ON e.id=a.employee_id
      WHERE a.store_id=_store AND a.work_date=_date), '[]'::jsonb),
    'unscheduled', coalesce((SELECT jsonb_agg(private.v1_att_json(r) || jsonb_build_object('name', e.full_name) ORDER BY r.check_in_at)
      FROM public.attendance_records r JOIN public.employees e ON e.id=r.employee_id
      WHERE r.store_id=_store AND r.work_date=_date AND r.assignment_id IS NULL), '[]'::jsonb),
    'employees', coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'name',e.full_name) ORDER BY e.full_name)
      FROM public.employees e WHERE e.store_id=_store AND e.status='active'), '[]'::jsonb));
END $$;

ALTER TABLE public.schedule_assignments DROP COLUMN leave_at, DROP COLUMN leave_by, DROP COLUMN leave_reason;
ALTER TABLE public.attendance_records DROP COLUMN ot_at, DROP COLUMN ot_by, DROP COLUMN ot_reason, DROP COLUMN ot_minutes;

CREATE OR REPLACE FUNCTION public.brewsip_schedule_contract() RETURNS int LANGUAGE sql IMMUTABLE SET search_path='' AS $$ SELECT 17 $$;
