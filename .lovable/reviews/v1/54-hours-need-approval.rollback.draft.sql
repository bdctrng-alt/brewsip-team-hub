-- Rollback of 54: earlier bodies back (checked by fingerprint), new functions dropped; pay_* columns stay.
CREATE FUNCTION pg_temp.once54(d text, a text, b text) RETURNS text LANGUAGE plpgsql AS $f$
BEGIN
  IF (length(d) - length(replace(d, a, ''))) <> length(a) THEN RAISE EXCEPTION '54: expected exactly one "%"', left(a, 80); END IF;
  RETURN replace(d, a, b);
END $f$;
DO $patch$
DECLARE d text;
BEGIN
  d := pg_get_functiondef('private.v1_att_ot(public.attendance_records)'::regprocedure);
  d := pg_temp.once54(d, $q$WHEN r.assignment_id IS NOT NULL AND r.ot_reason IS NOT NULL THEN coalesce(r.ot_minutes, 0)$q$, $q$WHEN r.ot_reason IS NOT NULL THEN coalesce(r.ot_minutes, 0)$q$);
  EXECUTE d;
  IF md5(pg_get_functiondef('private.v1_att_ot(public.attendance_records)'::regprocedure)) <> 'ed522358fe7a32b6cfeea9180c30d2c4' THEN RAISE EXCEPTION '54 rollback: private.v1_att_ot(public.attendance_records) differs from before 54'; END IF;
  d := pg_get_functiondef('private.v1_att_json(public.attendance_records)'::regprocedure);
  d := pg_temp.once54(d, $q$'paid_minutes', private.v1_att_minutes(r), 'pay_status', private.v1_att_pay_status(r), 'pay_note', r.pay_note, 'pay_by_name', CASE WHEN r.pay_by IS NULL THEN NULL ELSE private.v1_person_label(r.pay_by) END, 'self', private.v1_is_self(r.employee_id),$q$, $q$'paid_minutes', private.v1_att_minutes(r),$q$);
  EXECUTE d;
  IF md5(pg_get_functiondef('private.v1_att_json(public.attendance_records)'::regprocedure)) <> 'f8d2df7ddcf83dcd74e173e5317416d7' THEN RAISE EXCEPTION '54 rollback: private.v1_att_json(public.attendance_records) differs from before 54'; END IF;
  d := pg_get_functiondef('private.v1_status_guard()'::regprocedure);
  d := pg_temp.once54(d, $q$IF NOT private.is_owner() AND NEW.user_id IS DISTINCT FROM auth.uid() AND private.v1_user_top_rank(NEW.user_id) >= private.v1_my_rank(NEW.store_id) THEN RAISE EXCEPTION 'Chỉ đổi trạng thái được người có cấp thấp hơn bạn' USING ERRCODE='42501'; END IF;
  IF NEW.status='resigned' THEN$q$, $q$IF NEW.status='resigned' THEN$q$);
  EXECUTE d;
  IF md5(pg_get_functiondef('private.v1_status_guard()'::regprocedure)) <> '4a100de02be39fc50c752a6a0711e233' THEN RAISE EXCEPTION '54 rollback: private.v1_status_guard() differs from before 54'; END IF;
  d := pg_get_functiondef('public.brewsip_set_probation(uuid,boolean)'::regprocedure);
  d := pg_temp.once54(d, $q$PERFORM private.v1_not_self(_employee);
  UPDATE public.employees SET is_probation=_on$q$, $q$UPDATE public.employees SET is_probation=_on$q$);
  EXECUTE d;
  IF md5(pg_get_functiondef('public.brewsip_set_probation(uuid,boolean)'::regprocedure)) <> '96cc865f25e5ddab61bc66342fd72ef6' THEN RAISE EXCEPTION '54 rollback: public.brewsip_set_probation(uuid,boolean) differs from before 54'; END IF;
  d := pg_get_functiondef('public.brewsip_timesheet_save(uuid,text,jsonb)'::regprocedure);
  d := pg_temp.once54(d, $q$PERFORM private.v1_not_self((x->>'employee_id')::uuid);
    IF x->>'hours' IS NULL THEN RAISE EXCEPTION 'Chưa nhập giờ làm của %', (SELECT e.full_name FROM public.employees e WHERE e.id::text=x->>'employee_id'); END IF;
    INSERT INTO public.monthly_timesheets($q$, $q$INSERT INTO public.monthly_timesheets($q$);
  EXECUTE d;
  IF md5(pg_get_functiondef('public.brewsip_timesheet_save(uuid,text,jsonb)'::regprocedure)) <> '9302ce5d3e6b6ab399349a543ab7f63d' THEN RAISE EXCEPTION '54 rollback: public.brewsip_timesheet_save(uuid,text,jsonb) differs from before 54'; END IF;
  d := pg_get_functiondef('public.brewsip_timesheet_from_attendance(uuid,text)'::regprocedure);
  d := pg_temp.once54(d, $q$'forgot_out', coalesce(rec.forgot,0), 'pending', coalesce(rec.wait,0), 'self', private.v1_is_self(p.id),$q$, $q$'forgot_out', coalesce(rec.forgot,0),$q$);
  d := pg_temp.once54(d, $q$count(*) FILTER (WHERE private.v1_att_pending(r)) AS wait, count(*) AS n
$q$, $q$count(*) AS n
$q$);
  EXECUTE d;
  IF md5(pg_get_functiondef('public.brewsip_timesheet_from_attendance(uuid,text)'::regprocedure)) <> '48f62f42c16faba5ac9db1ea15dd7680' THEN RAISE EXCEPTION '54 rollback: public.brewsip_timesheet_from_attendance(uuid,text) differs from before 54'; END IF;
  d := pg_get_functiondef('public.brewsip_attendance_fix(uuid,uuid,uuid,uuid,date,timestamptz,timestamptz,text)'::regprocedure);
  d := pg_temp.once54(d, $q$PERFORM private.v1_att_pay_by_fix(id_);
  RETURN id_;$q$, $q$RETURN id_;$q$);
  d := pg_temp.once54(d, $q$PERFORM private.v1_not_self(coalesce(a.employee_id, _employee));
  INSERT INTO public.attendance_records(store_id,$q$, $q$INSERT INTO public.attendance_records(store_id,$q$);
  d := pg_temp.once54(d, $q$WHERE id=r.id;
    PERFORM private.v1_att_pay_by_fix(r.id);
$q$, $q$WHERE id=r.id;
$q$);
  d := pg_temp.once54(d, $q$PERFORM private.v1_not_self(r.employee_id);
    INSERT INTO public.attendance_corrections(record_id, old_in, old_out, new_in, new_out, reason, corrected_by)
    VALUES (r.id,$q$, $q$INSERT INTO public.attendance_corrections(record_id, old_in, old_out, new_in, new_out, reason, corrected_by)
    VALUES (r.id,$q$);
  EXECUTE d;
  IF md5(pg_get_functiondef('public.brewsip_attendance_fix(uuid,uuid,uuid,uuid,date,timestamptz,timestamptz,text)'::regprocedure)) <> 'ddd2eb38232ed4263ffb2015bc5fe961' THEN RAISE EXCEPTION '54 rollback: public.brewsip_attendance_fix(uuid,uuid,uuid,uuid,date,timestamptz,timestamptz,text) differs from before 54'; END IF;
  d := pg_get_functiondef('public.brewsip_attendance_ot(uuid,integer,text)'::regprocedure);
  d := pg_temp.once54(d, $q$PERFORM private.v1_not_self(r.employee_id);
  IF r.assignment_id IS NULL THEN RAISE EXCEPTION 'Chấm công ngoài lịch: hãy dùng "Duyệt giờ"'; END IF;
  IF _minutes IS NULL OR _minutes < 0$q$, $q$IF _minutes IS NULL OR _minutes < 0$q$);
  EXECUTE d;
  IF md5(pg_get_functiondef('public.brewsip_attendance_ot(uuid,integer,text)'::regprocedure)) <> 'e173caacc265fbf69951fd4db4b2bab9' THEN RAISE EXCEPTION '54 rollback: public.brewsip_attendance_ot(uuid,integer,text) differs from before 54'; END IF;
  d := pg_get_functiondef('public.brewsip_attendance_late(uuid,text,text)'::regprocedure);
  d := pg_temp.once54(d, $q$PERFORM private.v1_not_self(r.employee_id);
  IF _status NOT IN ('excused', 'unexcused', 'clear')$q$, $q$IF _status NOT IN ('excused', 'unexcused', 'clear')$q$);
  EXECUTE d;
  IF md5(pg_get_functiondef('public.brewsip_attendance_late(uuid,text,text)'::regprocedure)) <> '41a519ee50548ff76f9031e9d261faea' THEN RAISE EXCEPTION '54 rollback: public.brewsip_attendance_late(uuid,text,text) differs from before 54'; END IF;
  d := pg_get_functiondef('public.brewsip_attendance_early(uuid,text,text)'::regprocedure);
  d := pg_temp.once54(d, $q$PERFORM private.v1_not_self(r.employee_id);
  IF _status NOT IN ('excused', 'unexcused', 'clear')$q$, $q$IF _status NOT IN ('excused', 'unexcused', 'clear')$q$);
  EXECUTE d;
  IF md5(pg_get_functiondef('public.brewsip_attendance_early(uuid,text,text)'::regprocedure)) <> '3e11cdf9d5e30b82e45000e8f5affa19' THEN RAISE EXCEPTION '54 rollback: public.brewsip_attendance_early(uuid,text,text) differs from before 54'; END IF;
  d := pg_get_functiondef('public.brewsip_attendance_leave(uuid,text)'::regprocedure);
  d := pg_temp.once54(d, $q$PERFORM private.v1_not_self(a.employee_id);
  IF EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id$q$, $q$IF EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id$q$);
  EXECUTE d;
  IF md5(pg_get_functiondef('public.brewsip_attendance_leave(uuid,text)'::regprocedure)) <> '1648431956de073cfe4e3d35c9eb738f' THEN RAISE EXCEPTION '54 rollback: public.brewsip_attendance_leave(uuid,text) differs from before 54'; END IF;
  d := pg_get_functiondef('public.brewsip_payroll_save(uuid,text,jsonb,boolean)'::regprocedure);
  d := pg_temp.once54(d, $q$IF _submit THEN PERFORM private.v1_require_no_pending(_store, _month); END IF;
  IF sh.id IS NULL THEN$q$, $q$IF sh.id IS NULL THEN$q$);
  EXECUTE d;
  IF md5(pg_get_functiondef('public.brewsip_payroll_save(uuid,text,jsonb,boolean)'::regprocedure)) <> '65064fa483f92b85a914eb23b625cb88' THEN RAISE EXCEPTION '54 rollback: public.brewsip_payroll_save(uuid,text,jsonb,boolean) differs from before 54'; END IF;
  d := pg_get_functiondef('public.brewsip_approval_inbox()'::regprocedure);
  d := pg_temp.once54(d, $q$WHERE a.store_id = s.id AND a.leave_reason IS NULL AND NOT private.v1_is_self(a.employee_id)$q$, $q$WHERE a.store_id = s.id AND a.leave_reason IS NULL$q$);
  d := pg_temp.once54(d, $q$AND r.check_in_at IS NOT NULL AND NOT private.v1_is_self(r.employee_id)
$q$, $q$AND r.check_in_at IS NOT NULL
$q$);
  d := pg_temp.once54(d, $q$OR private.v1_att_pending(r)$q$, $q$OR (r.assignment_id IS NOT NULL AND coalesce((x.j->>'forgot_out')::boolean, false))$q$);
  EXECUTE d;
  IF md5(pg_get_functiondef('public.brewsip_approval_inbox()'::regprocedure)) <> 'eb6c10b5b53c92097270130aaa8da74f' THEN RAISE EXCEPTION '54 rollback: public.brewsip_approval_inbox() differs from before 54'; END IF;
END $patch$;
CREATE OR REPLACE FUNCTION private.v1_att_minutes(r public.attendance_records)
 RETURNS integer
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT CASE
    WHEN r.check_in_at IS NULL THEN 0
    WHEN r.sched_start IS NULL THEN
      CASE WHEN r.check_out_at IS NULL THEN 0
           ELSE floor(extract(epoch FROM r.check_out_at - r.check_in_at) / 60)::int END
    ELSE greatest(0, floor(extract(epoch FROM
      least(coalesce(r.check_out_at, CASE WHEN now() > private.v1_vn_ts(r.work_date, r.sched_end)
            THEN private.v1_vn_ts(r.work_date, r.sched_end) END),
            private.v1_vn_ts(r.work_date, r.sched_end))
      - greatest(r.check_in_at, private.v1_vn_ts(r.work_date, r.sched_start))) / 60)::int)
  END
$function$;
DROP FUNCTION public.brewsip_attendance_approve(uuid, integer, text);
DROP FUNCTION private.v1_require_no_pending(uuid, text);
DROP FUNCTION private.v1_att_pay_by_fix(uuid);
DROP FUNCTION private.v1_att_pay_status(public.attendance_records);
DROP FUNCTION private.v1_att_pending(public.attendance_records);
DROP FUNCTION private.v1_not_self(uuid);
DROP FUNCTION private.v1_is_self(uuid);
