-- 39: back-to-back shifts need no Ra ca / Vào ca in between (Owner 2026-12-20: "nếu nhân viên làm ca sáng + ca chiều +
-- ca tối thì không cần checkout/in giữa các ca").
-- private.v1_att_roll(employee): while the person's open record belongs to a shift that has ended, and the next published
-- shift that day at the same store starts at that end (gap up to 15 minutes) and began more than 15 minutes ago, the open
-- record is closed at its shift end and a record for the next shift is opened at that shift's start (no QR device =
-- "nối ca"). The 15-minute wait keeps the old habit working: Ra ca at 12:05 then Vào ca again still gives two normal
-- records. Each shift keeps its own record, so lateness, pay clipping, meal allowance and payroll work as before.
-- Rolled on: every QR scan/punch, the manager's Chấm công day, the staff's own history. v1_on_shift also counts a
-- person as on shift while they have an open punch and a shift of theirs at that store is running.
-- v1_att_json adds auto_in / auto_out (times filled by nối ca). Rollback: 39-back-to-back-shifts.rollback.draft.sql.

CREATE OR REPLACE FUNCTION private.v1_att_roll(_employee uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE o public.attendance_records; a public.schedule_assignments; i int := 0;
BEGIN
  LOOP
    i := i + 1;
    EXIT WHEN i > 8;
    o := NULL; a := NULL;
    SELECT * INTO o FROM public.attendance_records
    WHERE employee_id=_employee AND check_in_at IS NOT NULL AND check_out_at IS NULL
      AND assignment_id IS NOT NULL AND sched_end IS NOT NULL
      AND work_date >= private.v1_now_vn()::date - 1
      AND check_in_at < private.v1_vn_ts(work_date, sched_end)
    ORDER BY check_in_at DESC LIMIT 1 FOR UPDATE;
    EXIT WHEN o.id IS NULL;
    SELECT x.* INTO a FROM public.schedule_assignments x JOIN public.schedule_weeks w ON w.id=x.week_id AND w.status='published'
    WHERE x.employee_id=_employee AND x.store_id=o.store_id AND x.work_date=o.work_date
      AND x.leave_reason IS NULL
      AND x.start_time >= o.sched_end AND x.start_time <= o.sched_end + interval '15 minutes'
      AND now() >= private.v1_vn_ts(x.work_date, x.start_time) + interval '15 minutes'
      AND NOT EXISTS (SELECT 1 FROM public.attendance_records y WHERE y.assignment_id=x.id)
    ORDER BY x.start_time LIMIT 1;
    EXIT WHEN a.id IS NULL;
    UPDATE public.attendance_records SET check_out_at=private.v1_vn_ts(o.work_date, o.sched_end), out_source='qr', out_device=NULL,
      updated_at=now()
    WHERE id=o.id;
    INSERT INTO public.attendance_records(store_id, employee_id, work_date, assignment_id, shift_name, sched_start, sched_end,
      check_in_at, in_source, in_device, updated_by)
    VALUES (o.store_id, _employee, o.work_date, a.id, a.shift_name, a.start_time, a.end_time,
      private.v1_vn_ts(a.work_date, a.start_time), 'qr', NULL, NULL);
  END LOOP;
END $function$;
REVOKE ALL ON FUNCTION private.v1_att_roll(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION private.v1_att_json(r attendance_records)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT jsonb_build_object('id', r.id, 'store_id', r.store_id, 'employee_id', r.employee_id, 'date', r.work_date, 'assignment_id', r.assignment_id,
    'shift_name', r.shift_name, 'start', to_char(r.sched_start,'HH24:MI'), 'end', to_char(r.sched_end,'HH24:MI'),
    'check_in', r.check_in_at, 'check_out', r.check_out_at, 'in_source', r.in_source, 'out_source', r.out_source,
    'auto_in', r.in_source = 'qr' AND r.in_device IS NULL AND r.check_in_at IS NOT NULL,
    'auto_out', r.out_source = 'qr' AND r.out_device IS NULL AND r.check_out_at IS NOT NULL,
    'late_minutes', private.v1_att_late(r),
    'late', private.v1_att_late(r) > 10,
    'late_status', r.late_status, 'late_reason', r.late_reason, 'late_at', r.late_at,
    'late_by_name', CASE WHEN r.late_by IS NULL THEN NULL ELSE private.v1_person_label(r.late_by) END,
    'late_violation_id', r.late_violation_id,
    'paid_minutes', private.v1_att_minutes(r),
    'ot_minutes', r.ot_minutes, 'ot_reason', r.ot_reason,
    'forgot_out', r.check_out_at IS NULL AND r.sched_end IS NOT NULL AND now() > private.v1_vn_ts(r.work_date, r.sched_end),
    'corrections', coalesce((SELECT jsonb_agg(jsonb_build_object('old_in',c.old_in,'old_out',c.old_out,'new_in',c.new_in,'new_out',c.new_out,
        'reason',c.reason,'by',c.corrected_by,'at',c.corrected_at) ORDER BY c.corrected_at)
        FROM public.attendance_corrections c WHERE c.record_id = r.id), '[]'::jsonb))
$function$;

CREATE OR REPLACE FUNCTION public.brewsip_attendance_punch(_code text, _action text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE k public.kiosk_devices; me uuid; nowvn timestamp := private.v1_now_vn(); today date := private.v1_now_vn()::date;
  o public.attendance_records; a public.schedule_assignments; r public.attendance_records;
BEGIN
  k := private.v1_qr_check(_code);
  me := private.v1_my_employee(k.store_id);
  IF me IS NULL THEN RAISE EXCEPTION 'Tài khoản của bạn không thuộc cửa hàng này'; END IF;
  -- Back-to-back shifts (39): move an open punch on to the next shift before anything else.
  PERFORM private.v1_att_roll(me);
  SELECT * INTO o FROM public.attendance_records WHERE employee_id=me AND check_in_at IS NOT NULL AND check_out_at IS NULL
    AND work_date >= today - 1 ORDER BY check_in_at DESC LIMIT 1 FOR UPDATE;
  IF _action = 'in' THEN
    IF o.id IS NOT NULL THEN
      RAISE EXCEPTION 'Bạn đang trong ca % (vào lúc %). Bấm Ra ca trước.', coalesce(o.shift_name,'ngoài lịch'),
        to_char(o.check_in_at AT TIME ZONE 'Asia/Ho_Chi_Minh','HH24:MI');
    END IF;
    -- The published shift today whose window (60 min before start → end) contains now, not yet used.
    SELECT x.* INTO a FROM public.schedule_assignments x JOIN public.schedule_weeks w ON w.id=x.week_id AND w.status='published'
    WHERE x.employee_id=me AND x.store_id=k.store_id AND x.work_date=today
      AND nowvn::time >= x.start_time - interval '60 minutes' AND nowvn::time < x.end_time
      AND NOT EXISTS (SELECT 1 FROM public.attendance_records y WHERE y.assignment_id=x.id)
    ORDER BY x.start_time LIMIT 1;
    INSERT INTO public.attendance_records(store_id, employee_id, work_date, assignment_id, shift_name, sched_start, sched_end,
      check_in_at, in_source, in_device, updated_by)
    VALUES (k.store_id, me, today, a.id, a.shift_name, a.start_time, a.end_time, now(), 'qr', k.id, auth.uid())
    RETURNING * INTO r;
  ELSIF _action = 'out' THEN
    IF o.id IS NULL THEN RAISE EXCEPTION 'Bạn chưa bấm Vào ca, nên chưa Ra ca được. Báo Quản lý nếu quên.'; END IF;
    IF o.store_id <> k.store_id THEN RAISE EXCEPTION 'Bạn vào ca ở cửa hàng khác. Quét mã ở cửa hàng đó.'; END IF;
    UPDATE public.attendance_records SET check_out_at=now(), out_source='qr', out_device=k.id, updated_by=auth.uid(), updated_at=now()
    WHERE id=o.id RETURNING * INTO r;
  ELSE
    RAISE EXCEPTION 'Thao tác không hợp lệ';
  END IF;
  RETURN private.v1_att_json(r);
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_attendance_scan(_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 VOLATILE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE k public.kiosk_devices; me uuid; today date := private.v1_now_vn()::date; o public.attendance_records;
BEGIN
  k := private.v1_qr_check(_code);
  me := private.v1_my_employee(k.store_id);
  IF me IS NULL THEN RAISE EXCEPTION 'Tài khoản của bạn không thuộc cửa hàng này'; END IF;
  PERFORM private.v1_att_roll(me);
  SELECT * INTO o FROM public.attendance_records WHERE employee_id=me AND check_in_at IS NOT NULL AND check_out_at IS NULL
    AND work_date >= today - 1 ORDER BY check_in_at DESC LIMIT 1;
  RETURN jsonb_build_object(
    'store_name', (SELECT store_name FROM public.stores WHERE id=k.store_id),
    'open', CASE WHEN o.id IS NULL THEN NULL ELSE private.v1_att_json(o) END,
    'today', coalesce((SELECT jsonb_agg(jsonb_build_object('shift_name',a.shift_name,'start',to_char(a.start_time,'HH24:MI'),
        'end',to_char(a.end_time,'HH24:MI'),'done', EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id))
        ORDER BY a.start_time)
      FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id=a.week_id AND w.status='published'
      WHERE a.employee_id=me AND a.work_date=today AND a.store_id=k.store_id), '[]'::jsonb));
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_attendance_day(_store uuid, _date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 VOLATILE SECURITY DEFINER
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
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_my_attendance(_from date, _to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 VOLATILE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF NOT private.is_active_user() THEN RETURN '[]'::jsonb; END IF;
  PERFORM private.v1_att_roll(e.id) FROM public.employees e WHERE e.user_id=auth.uid();
  RETURN (SELECT coalesce(jsonb_agg(private.v1_att_json(r) ORDER BY r.work_date DESC, r.check_in_at DESC), '[]'::jsonb)
    FROM public.attendance_records r JOIN public.employees e ON e.id=r.employee_id AND e.user_id=auth.uid()
    WHERE r.work_date BETWEEN _from AND least(_to, _from + 62));
END $function$;

CREATE OR REPLACE FUNCTION private.v1_on_shift(_store uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.attendance_records r JOIN public.employees e ON e.id=r.employee_id AND e.user_id=auth.uid()
    WHERE r.store_id=_store AND r.work_date BETWEEN private.v1_now_vn()::date - 1 AND private.v1_now_vn()::date
      AND r.check_in_at IS NOT NULL AND r.check_in_at <= now() + interval '5 minutes'
      AND ((r.check_out_at IS NULL AND r.check_in_at > now() - interval '16 hours'
            AND (r.sched_end IS NULL OR now() <= private.v1_vn_ts(r.work_date, r.sched_end) + interval '60 minutes'
                 -- back-to-back shifts (39): still punched in and another shift of theirs here is running
                 OR EXISTS (SELECT 1 FROM public.schedule_assignments x JOIN public.schedule_weeks w ON w.id=x.week_id AND w.status='published'
                            WHERE x.employee_id=r.employee_id AND x.store_id=_store AND x.work_date=r.work_date
                              AND now() >= private.v1_vn_ts(x.work_date, x.start_time) - interval '60 minutes'
                              AND now() <= private.v1_vn_ts(x.work_date, x.end_time) + interval '60 minutes')))
           OR r.check_out_at > now() - interval '30 minutes'))
$function$;
