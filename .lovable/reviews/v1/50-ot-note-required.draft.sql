-- 50 (Staging migration name v1_49_ot_note_required; 49 is op_sees_payroll) — Ra ca more than 10 minutes outside the shift needs the staff member's reason (Owner 2026-12-22:
-- "khi nhân viên checkout quá 10 phút bắt buộc phải ghi lí do"). The reason is typed on the Ra ca screen
-- and saved with the punch (attendance_records.ot_note, SQL 47).
-- New: private.v1_att_outside_at(record, time) = minutes outside the shift if the person left at that time;
-- private.v1_att_punch(code, action, note, require_note) = the SQL 48 punch body + the reason rule;
-- public.brewsip_attendance_punch(code, action, note) (new, used by the app) requires the reason;
-- public.brewsip_attendance_punch(code, action) keeps working without it (old app until Publish);
-- brewsip_attendance_scan returns out_outside (minutes outside the shift if Ra ca now).
BEGIN;

CREATE OR REPLACE FUNCTION private.v1_att_outside_at(o public.attendance_records, t timestamptz)
RETURNS int LANGUAGE plpgsql STABLE SET search_path TO '' AS $$
DECLARE r public.attendance_records := o;
BEGIN
  IF o.check_in_at IS NULL OR o.assignment_id IS NULL OR o.sched_start IS NULL THEN RETURN 0; END IF;
  r.check_out_at := greatest(t, o.check_in_at);
  RETURN greatest(0, round(extract(epoch FROM r.check_out_at - r.check_in_at) / 60)::int - private.v1_att_minutes(r));
END $$;
REVOKE ALL ON FUNCTION private.v1_att_outside_at(public.attendance_records, timestamptz) FROM public, anon, authenticated;

CREATE OR REPLACE FUNCTION private.v1_att_punch(_code text, _action text, _note text, _require_note boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE k public.kiosk_devices; me uuid; t timestamptz; nowvn timestamp; today date;
  o public.attendance_records; a public.schedule_assignments; r public.attendance_records;
  n text := nullif(btrim(coalesce(_note, '')), '');
BEGIN
  k := private.v1_qr_check(_code);
  t := private.v1_qr_time(_code);
  nowvn := t AT TIME ZONE 'Asia/Ho_Chi_Minh';
  today := nowvn::date;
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
    -- 48: an earlier punch of this person must not end after the scanned time.
    IF EXISTS (SELECT 1 FROM public.attendance_records y WHERE y.employee_id=me AND y.check_out_at > t) THEN
      t := now(); nowvn := t AT TIME ZONE 'Asia/Ho_Chi_Minh'; today := nowvn::date;
    END IF;
    -- The published shift that day whose window (60 min before start → end) contains the scan time, not yet used.
    SELECT x.* INTO a FROM public.schedule_assignments x JOIN public.schedule_weeks w ON w.id=x.week_id AND w.status='published'
    WHERE x.employee_id=me AND x.store_id=k.store_id AND x.work_date=today
      AND nowvn::time >= x.start_time - interval '60 minutes' AND nowvn::time < x.end_time
      AND NOT EXISTS (SELECT 1 FROM public.attendance_records y WHERE y.assignment_id=x.id)
    ORDER BY x.start_time LIMIT 1;
    INSERT INTO public.attendance_records(store_id, employee_id, work_date, assignment_id, shift_name, sched_start, sched_end,
      check_in_at, in_source, in_device, updated_by)
    VALUES (k.store_id, me, today, a.id, a.shift_name, a.start_time, a.end_time, t, 'qr', k.id, auth.uid())
    RETURNING * INTO r;
  ELSIF _action = 'out' THEN
    IF o.id IS NULL THEN RAISE EXCEPTION 'Bạn chưa bấm Vào ca, nên chưa Ra ca được. Báo Quản lý nếu quên.'; END IF;
    IF o.store_id <> k.store_id THEN RAISE EXCEPTION 'Bạn vào ca ở cửa hàng khác. Quét mã ở cửa hàng đó.'; END IF;
    -- 50: more than 10 minutes outside the shift needs the staff member's reason.
    IF _require_note AND n IS NULL AND private.v1_att_outside_at(o, t) > private.v1_ot_auto_max() THEN
      RAISE EXCEPTION 'Bạn làm ngoài giờ ca quá % phút. Ghi lý do rồi bấm Ra ca.', private.v1_ot_auto_max();
    END IF;
    IF n IS NOT NULL AND length(n) > 500 THEN RAISE EXCEPTION 'Lý do tối đa 500 ký tự'; END IF;
    UPDATE public.attendance_records SET check_out_at=greatest(t, o.check_in_at), out_source='qr', out_device=k.id,
      ot_note=CASE WHEN n IS NOT NULL AND ot_reason IS NULL THEN n ELSE ot_note END,
      ot_note_at=CASE WHEN n IS NOT NULL AND ot_reason IS NULL THEN now() ELSE ot_note_at END,
      updated_by=auth.uid(), updated_at=now()
    WHERE id=o.id RETURNING * INTO r;
  ELSE
    RAISE EXCEPTION 'Thao tác không hợp lệ';
  END IF;
  RETURN private.v1_att_json(r);
END $function$;
REVOKE ALL ON FUNCTION private.v1_att_punch(text, text, text, boolean) FROM public, anon, authenticated;

-- Old app (until Publish): same as SQL 48, no reason needed.
CREATE OR REPLACE FUNCTION public.brewsip_attendance_punch(_code text, _action text)
 RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO ''
AS $$ SELECT private.v1_att_punch(_code, _action, NULL, false) $$;

-- New app: reason required when Ra ca is more than 10 minutes outside the shift.
CREATE OR REPLACE FUNCTION public.brewsip_attendance_punch(_code text, _action text, _note text)
 RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO ''
AS $$ SELECT private.v1_att_punch(_code, _action, _note, true) $$;
REVOKE ALL ON FUNCTION public.brewsip_attendance_punch(text, text, text) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_attendance_punch(text, text, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.brewsip_attendance_scan(_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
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
    'code_at', private.v1_qr_time(_code),
    'open', CASE WHEN o.id IS NULL THEN NULL ELSE private.v1_att_json(o) END,
    'out_outside', CASE WHEN o.id IS NULL THEN 0 ELSE private.v1_att_outside_at(o, private.v1_qr_time(_code)) END,
    'note_after', private.v1_ot_auto_max(),
    'today', coalesce((SELECT jsonb_agg(jsonb_build_object('shift_name',a.shift_name,'start',to_char(a.start_time,'HH24:MI'),
        'end',to_char(a.end_time,'HH24:MI'),'done', EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id))
        ORDER BY a.start_time)
      FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id=a.week_id AND w.status='published'
      WHERE a.employee_id=me AND a.work_date=today AND a.store_id=k.store_id), '[]'::jsonb));
END $function$;

COMMIT;
