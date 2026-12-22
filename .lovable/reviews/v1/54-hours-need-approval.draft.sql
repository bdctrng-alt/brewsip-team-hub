-- 54 — Hours need a manager before they are paid; nobody decides on their own record (audit 2026-12-22, stage 1).
-- L3 A scheduled shift with no Ra ca pays 0 until a manager confirms the time (was: paid to the shift end).
-- L4 An off-schedule punch pays 0 until a manager approves minutes (was: paid in full). A manager who types both
--    times (Sửa / Thêm chấm công ngoài lịch) approves that length. Both count in "Việc cần bạn duyệt", and
--    "Gửi duyệt" on Bảng lương is refused while any are left in the month.
-- L7 Fixing punches, overtime, late, early, leave, typed hours and probation: not for oneself, except the Owner.
-- L8 Only someone of a higher rank changes a person's work status (a Quản lý could resign a Partner).
-- L1 (database side) "Nhập giờ làm" refuses a row without hours instead of storing 0.
-- Bodies are patched by exact text and the script stops if a fingerprint differs (Staging = Production before).
-- Publish the app together with this: the previous screen sends the manager's own row, which is now refused.
-- Rollback: 54-hours-need-approval.rollback.draft.sql (keeps the pay_* columns and their data).
ALTER TABLE public.attendance_records
  ADD COLUMN IF NOT EXISTS pay_minutes integer CHECK (pay_minutes >= 0),
  ADD COLUMN IF NOT EXISTS pay_by uuid,
  ADD COLUMN IF NOT EXISTS pay_at timestamptz,
  ADD COLUMN IF NOT EXISTS pay_note text;

CREATE OR REPLACE FUNCTION private.v1_is_self(_employee uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- True when a non-Owner looks at their own employee record.
  SELECT NOT private.is_owner() AND EXISTS (SELECT 1 FROM public.employees e WHERE e.id=_employee AND e.user_id=auth.uid())
$function$;
CREATE OR REPLACE FUNCTION private.v1_not_self(_employee uuid)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF private.v1_is_self(_employee) THEN
    RAISE EXCEPTION 'Không tự sửa hoặc duyệt cho chính mình được; nhờ quản lý khác, Partner hoặc Owner' USING ERRCODE='42501';
  END IF;
END $function$;

CREATE OR REPLACE FUNCTION private.v1_att_pending(r public.attendance_records)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT r.check_in_at IS NOT NULL AND CASE
    WHEN r.sched_start IS NOT NULL THEN r.check_out_at IS NULL AND now() > private.v1_vn_ts(r.work_date, r.sched_end)
    WHEN r.check_out_at IS NULL THEN r.work_date < private.v1_now_vn()::date
    ELSE r.pay_by IS NULL END
$function$;
CREATE OR REPLACE FUNCTION private.v1_att_pay_status(r public.attendance_records)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT CASE WHEN private.v1_att_pending(r) THEN 'pending'
    WHEN r.sched_start IS NULL AND r.check_out_at IS NOT NULL THEN CASE WHEN r.pay_minutes > 0 THEN 'approved' ELSE 'refused' END END
$function$;
-- Off-schedule record typed by a manager: the length they typed is the approved time (cleared with no Ra ca).
CREATE OR REPLACE FUNCTION private.v1_att_pay_by_fix(_record uuid)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  UPDATE public.attendance_records SET
    pay_minutes = CASE WHEN check_out_at IS NULL THEN NULL ELSE floor(extract(epoch FROM check_out_at - check_in_at) / 60)::int END,
    pay_by = CASE WHEN check_out_at IS NULL THEN NULL ELSE auth.uid() END,
    pay_at = CASE WHEN check_out_at IS NULL THEN NULL ELSE now() END,
    pay_note = NULL
  WHERE id=_record AND assignment_id IS NULL
$function$;
CREATE OR REPLACE FUNCTION private.v1_require_no_pending(_store uuid, _month text)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE n int; who text;
BEGIN
  SELECT count(*), string_agg(DISTINCT e.full_name || ' ' || to_char(r.work_date, 'DD/MM'), ', ') INTO n, who
  FROM public.attendance_records r JOIN public.employees e ON e.id=r.employee_id
  WHERE r.store_id=_store AND to_char(r.work_date, 'YYYY-MM')=_month AND private.v1_att_pending(r);
  IF n > 0 THEN
    RAISE EXCEPTION 'Còn % lượt chấm công chưa được duyệt nên chưa gửi được bảng lương: %. Vào Lịch làm → Chấm công để duyệt.', n, left(who, 400);
  END IF;
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_attendance_approve(_record uuid, _minutes integer, _note text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r public.attendance_records; m int; why text := nullif(btrim(coalesce(_note, '')), '');
BEGIN
  SELECT * INTO r FROM public.attendance_records WHERE id=_record FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_sched_admin(r.store_id) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên được duyệt giờ' USING ERRCODE='42501'; END IF;
  PERFORM private.v1_not_self(r.employee_id);
  IF r.assignment_id IS NOT NULL THEN RAISE EXCEPTION 'Lượt này đã gắn vào ca, không cần duyệt giờ'; END IF;
  IF r.check_in_at IS NULL OR r.check_out_at IS NULL THEN RAISE EXCEPTION 'Chưa có giờ ra, bấm Sửa để nhập trước'; END IF;
  m := floor(extract(epoch FROM r.check_out_at - r.check_in_at) / 60)::int;
  IF _minutes IS NULL OR _minutes < 0 OR _minutes > m THEN RAISE EXCEPTION 'Số phút duyệt phải từ 0 đến % (thời gian đã chấm)', m; END IF;
  IF length(coalesce(why, '')) > 400 THEN RAISE EXCEPTION 'Ghi chú tối đa 400 ký tự'; END IF;
  IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets b WHERE b.store_id=r.store_id AND b.month=to_char(r.work_date,'YYYY-MM') AND b.status IN ('submitted','approved'))
    OR EXISTS (SELECT 1 FROM public.payroll_sheets p WHERE p.store_id=r.store_id AND p.month=to_char(r.work_date,'YYYY-MM') AND p.status IN ('submitted','approved')) THEN
    RAISE EXCEPTION 'Bảng thưởng hoặc bảng lương tháng này đã gửi duyệt hoặc đã chốt, không sửa được';
  END IF;
  UPDATE public.attendance_records SET pay_minutes=_minutes, pay_by=auth.uid(), pay_at=now(), pay_note=why,
    updated_by=auth.uid(), updated_at=now() WHERE id=r.id RETURNING * INTO r;
  INSERT INTO public.attendance_corrections(record_id, old_in, old_out, new_in, new_out, reason, corrected_by)
  VALUES (r.id, r.check_in_at, r.check_out_at, r.check_in_at, r.check_out_at,
    CASE WHEN _minutes = 0 THEN 'Không tính giờ ngoài lịch' ELSE 'Duyệt ' || _minutes || ' phút ngoài lịch' END || coalesce(': ' || why, ''), auth.uid());
  RETURN private.v1_att_json(r);
END $function$;
REVOKE ALL ON FUNCTION private.v1_is_self(uuid), private.v1_not_self(uuid), private.v1_att_pending(public.attendance_records),
  private.v1_att_pay_status(public.attendance_records), private.v1_att_pay_by_fix(uuid), private.v1_require_no_pending(uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.brewsip_attendance_approve(uuid, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_attendance_approve(uuid, integer, text) TO authenticated;

CREATE OR REPLACE FUNCTION private.v1_att_minutes(r public.attendance_records)
 RETURNS integer
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT CASE
    -- 54: no Ra ca = nothing to pay yet (a manager confirms the time first).
    WHEN r.check_in_at IS NULL OR r.check_out_at IS NULL THEN 0
    -- 54: off-schedule = only the minutes a manager approved, never more than was worked.
    WHEN r.sched_start IS NULL THEN
      CASE WHEN r.pay_by IS NULL THEN 0
           ELSE least(coalesce(r.pay_minutes, 0), floor(extract(epoch FROM r.check_out_at - r.check_in_at) / 60)::int) END
    ELSE greatest(0, floor(extract(epoch FROM
      least(r.check_out_at, private.v1_vn_ts(r.work_date, r.sched_end))
      - greatest(r.check_in_at, private.v1_vn_ts(r.work_date, r.sched_start))) / 60)::int)
  END
$function$;

CREATE FUNCTION pg_temp.once54(d text, a text, b text) RETURNS text LANGUAGE plpgsql AS $f$
BEGIN
  IF (length(d) - length(replace(d, a, ''))) <> length(a) THEN RAISE EXCEPTION '54: expected exactly one "%"', left(a, 80); END IF;
  RETURN replace(d, a, b);
END $f$;
DO $patch$
DECLARE d text;
BEGIN
  d := pg_get_functiondef('private.v1_att_ot(public.attendance_records)'::regprocedure);
  IF md5(d) <> 'ed522358fe7a32b6cfeea9180c30d2c4' THEN RAISE EXCEPTION '54: private.v1_att_ot(public.attendance_records) has changed, review before running'; END IF;
  d := pg_temp.once54(d, $q$WHEN r.ot_reason IS NOT NULL THEN coalesce(r.ot_minutes, 0)$q$, $q$WHEN r.assignment_id IS NOT NULL AND r.ot_reason IS NOT NULL THEN coalesce(r.ot_minutes, 0)$q$);
  EXECUTE d;
  d := pg_get_functiondef('private.v1_att_json(public.attendance_records)'::regprocedure);
  IF md5(d) <> 'f8d2df7ddcf83dcd74e173e5317416d7' THEN RAISE EXCEPTION '54: private.v1_att_json(public.attendance_records) has changed, review before running'; END IF;
  d := pg_temp.once54(d, $q$'paid_minutes', private.v1_att_minutes(r),$q$, $q$'paid_minutes', private.v1_att_minutes(r), 'pay_status', private.v1_att_pay_status(r), 'pay_note', r.pay_note, 'pay_by_name', CASE WHEN r.pay_by IS NULL THEN NULL ELSE private.v1_person_label(r.pay_by) END, 'self', private.v1_is_self(r.employee_id),$q$);
  EXECUTE d;
  d := pg_get_functiondef('private.v1_status_guard()'::regprocedure);
  IF md5(d) <> '4a100de02be39fc50c752a6a0711e233' THEN RAISE EXCEPTION '54: private.v1_status_guard() has changed, review before running'; END IF;
  d := pg_temp.once54(d, $q$IF NEW.status='resigned' THEN$q$, $q$IF NOT private.is_owner() AND NEW.user_id IS DISTINCT FROM auth.uid() AND private.v1_user_top_rank(NEW.user_id) >= private.v1_my_rank(NEW.store_id) THEN RAISE EXCEPTION 'Chỉ đổi trạng thái được người có cấp thấp hơn bạn' USING ERRCODE='42501'; END IF;
  IF NEW.status='resigned' THEN$q$);
  EXECUTE d;
  d := pg_get_functiondef('public.brewsip_set_probation(uuid,boolean)'::regprocedure);
  IF md5(d) <> '96cc865f25e5ddab61bc66342fd72ef6' THEN RAISE EXCEPTION '54: public.brewsip_set_probation(uuid,boolean) has changed, review before running'; END IF;
  d := pg_temp.once54(d, $q$UPDATE public.employees SET is_probation=_on$q$, $q$PERFORM private.v1_not_self(_employee);
  UPDATE public.employees SET is_probation=_on$q$);
  EXECUTE d;
  d := pg_get_functiondef('public.brewsip_timesheet_save(uuid,text,jsonb)'::regprocedure);
  IF md5(d) <> '9302ce5d3e6b6ab399349a543ab7f63d' THEN RAISE EXCEPTION '54: public.brewsip_timesheet_save(uuid,text,jsonb) has changed, review before running'; END IF;
  d := pg_temp.once54(d, $q$INSERT INTO public.monthly_timesheets($q$, $q$PERFORM private.v1_not_self((x->>'employee_id')::uuid);
    IF x->>'hours' IS NULL THEN RAISE EXCEPTION 'Chưa nhập giờ làm của %', (SELECT e.full_name FROM public.employees e WHERE e.id::text=x->>'employee_id'); END IF;
    INSERT INTO public.monthly_timesheets($q$);
  EXECUTE d;
  d := pg_get_functiondef('public.brewsip_timesheet_from_attendance(uuid,text)'::regprocedure);
  IF md5(d) <> '48f62f42c16faba5ac9db1ea15dd7680' THEN RAISE EXCEPTION '54: public.brewsip_timesheet_from_attendance(uuid,text) has changed, review before running'; END IF;
  d := pg_temp.once54(d, $q$count(*) AS n
$q$, $q$count(*) FILTER (WHERE private.v1_att_pending(r)) AS wait, count(*) AS n
$q$);
  d := pg_temp.once54(d, $q$'forgot_out', coalesce(rec.forgot,0),$q$, $q$'forgot_out', coalesce(rec.forgot,0), 'pending', coalesce(rec.wait,0), 'self', private.v1_is_self(p.id),$q$);
  EXECUTE d;
  d := pg_get_functiondef('public.brewsip_attendance_fix(uuid,uuid,uuid,uuid,date,timestamptz,timestamptz,text)'::regprocedure);
  IF md5(d) <> 'ddd2eb38232ed4263ffb2015bc5fe961' THEN RAISE EXCEPTION '54: public.brewsip_attendance_fix(uuid,uuid,uuid,uuid,date,timestamptz,timestamptz,text) has changed, review before running'; END IF;
  d := pg_temp.once54(d, $q$INSERT INTO public.attendance_corrections(record_id, old_in, old_out, new_in, new_out, reason, corrected_by)
    VALUES (r.id,$q$, $q$PERFORM private.v1_not_self(r.employee_id);
    INSERT INTO public.attendance_corrections(record_id, old_in, old_out, new_in, new_out, reason, corrected_by)
    VALUES (r.id,$q$);
  d := pg_temp.once54(d, $q$WHERE id=r.id;
$q$, $q$WHERE id=r.id;
    PERFORM private.v1_att_pay_by_fix(r.id);
$q$);
  d := pg_temp.once54(d, $q$INSERT INTO public.attendance_records(store_id,$q$, $q$PERFORM private.v1_not_self(coalesce(a.employee_id, _employee));
  INSERT INTO public.attendance_records(store_id,$q$);
  d := pg_temp.once54(d, $q$RETURN id_;$q$, $q$PERFORM private.v1_att_pay_by_fix(id_);
  RETURN id_;$q$);
  EXECUTE d;
  d := pg_get_functiondef('public.brewsip_attendance_ot(uuid,integer,text)'::regprocedure);
  IF md5(d) <> 'e173caacc265fbf69951fd4db4b2bab9' THEN RAISE EXCEPTION '54: public.brewsip_attendance_ot(uuid,integer,text) has changed, review before running'; END IF;
  d := pg_temp.once54(d, $q$IF _minutes IS NULL OR _minutes < 0$q$, $q$PERFORM private.v1_not_self(r.employee_id);
  IF r.assignment_id IS NULL THEN RAISE EXCEPTION 'Chấm công ngoài lịch: hãy dùng "Duyệt giờ"'; END IF;
  IF _minutes IS NULL OR _minutes < 0$q$);
  EXECUTE d;
  d := pg_get_functiondef('public.brewsip_attendance_late(uuid,text,text)'::regprocedure);
  IF md5(d) <> '41a519ee50548ff76f9031e9d261faea' THEN RAISE EXCEPTION '54: public.brewsip_attendance_late(uuid,text,text) has changed, review before running'; END IF;
  d := pg_temp.once54(d, $q$IF _status NOT IN ('excused', 'unexcused', 'clear')$q$, $q$PERFORM private.v1_not_self(r.employee_id);
  IF _status NOT IN ('excused', 'unexcused', 'clear')$q$);
  EXECUTE d;
  d := pg_get_functiondef('public.brewsip_attendance_early(uuid,text,text)'::regprocedure);
  IF md5(d) <> '3e11cdf9d5e30b82e45000e8f5affa19' THEN RAISE EXCEPTION '54: public.brewsip_attendance_early(uuid,text,text) has changed, review before running'; END IF;
  d := pg_temp.once54(d, $q$IF _status NOT IN ('excused', 'unexcused', 'clear')$q$, $q$PERFORM private.v1_not_self(r.employee_id);
  IF _status NOT IN ('excused', 'unexcused', 'clear')$q$);
  EXECUTE d;
  d := pg_get_functiondef('public.brewsip_attendance_leave(uuid,text)'::regprocedure);
  IF md5(d) <> '1648431956de073cfe4e3d35c9eb738f' THEN RAISE EXCEPTION '54: public.brewsip_attendance_leave(uuid,text) has changed, review before running'; END IF;
  d := pg_temp.once54(d, $q$IF EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id$q$, $q$PERFORM private.v1_not_self(a.employee_id);
  IF EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id$q$);
  EXECUTE d;
  d := pg_get_functiondef('public.brewsip_payroll_save(uuid,text,jsonb,boolean)'::regprocedure);
  IF md5(d) <> '65064fa483f92b85a914eb23b625cb88' THEN RAISE EXCEPTION '54: public.brewsip_payroll_save(uuid,text,jsonb,boolean) has changed, review before running'; END IF;
  d := pg_temp.once54(d, $q$IF sh.id IS NULL THEN$q$, $q$IF _submit THEN PERFORM private.v1_require_no_pending(_store, _month); END IF;
  IF sh.id IS NULL THEN$q$);
  EXECUTE d;
  d := pg_get_functiondef('public.brewsip_approval_inbox()'::regprocedure);
  IF md5(d) <> 'eb6c10b5b53c92097270130aaa8da74f' THEN RAISE EXCEPTION '54: public.brewsip_approval_inbox() has changed, review before running'; END IF;
  d := pg_temp.once54(d, $q$OR (r.assignment_id IS NOT NULL AND coalesce((x.j->>'forgot_out')::boolean, false))$q$, $q$OR private.v1_att_pending(r)$q$);
  d := pg_temp.once54(d, $q$AND r.check_in_at IS NOT NULL
$q$, $q$AND r.check_in_at IS NOT NULL AND NOT private.v1_is_self(r.employee_id)
$q$);
  d := pg_temp.once54(d, $q$WHERE a.store_id = s.id AND a.leave_reason IS NULL$q$, $q$WHERE a.store_id = s.id AND a.leave_reason IS NULL AND NOT private.v1_is_self(a.employee_id)$q$);
  EXECUTE d;
END $patch$;
