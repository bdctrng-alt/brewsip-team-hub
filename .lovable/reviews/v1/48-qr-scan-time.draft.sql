-- 48 — A QR code stays usable for 10 minutes; Vào ca / Ra ca time = when the code was on the counter screen.
-- Owner 2026-12-20 ("Sửa qr"): Phương (Cát Linh) arrived 12:00, the app made her log in again and lost the code,
-- she checked in at 12:14 and was marked late. Now a staff member who has to log in first still gets the time
-- the code was shown (the 30-second window it belongs to). Fresh codes (≤ 90 s, as before) keep using now().
-- Changes: private.v1_qr_check accepts codes up to 20 windows old; new private.v1_qr_time(_code);
-- brewsip_attendance_punch uses that time (and picks the shift by it); brewsip_attendance_scan returns code_at.
BEGIN;

CREATE OR REPLACE FUNCTION private.v1_qr_max_age_windows() RETURNS int LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$ SELECT 20 $$;

CREATE OR REPLACE FUNCTION private.v1_qr_check(_code text)
 RETURNS kiosk_devices
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE p text[]; k public.kiosk_devices; w bigint; now_w bigint := private.v1_qr_window(now());
BEGIN
  p := string_to_array(coalesce(_code,''), '.');
  IF cardinality(p) <> 3 OR p[1] !~ '^[0-9a-f-]{36}$' OR p[2] !~ '^\d{1,12}$' OR p[3] !~ '^[0-9a-f]{16}$' THEN
    RAISE EXCEPTION 'Mã QR không đúng. Quét lại mã ở quầy.';
  END IF;
  SELECT * INTO k FROM public.kiosk_devices WHERE id = p[1]::uuid;
  IF NOT FOUND OR k.revoked_at IS NOT NULL THEN RAISE EXCEPTION 'Mã QR này không còn dùng được. Báo Quản lý.'; END IF;
  w := p[2]::bigint;
  IF w > now_w OR w < now_w - private.v1_qr_max_age_windows() THEN RAISE EXCEPTION 'Mã QR đã quá 10 phút. Quét lại mã mới ở quầy.'; END IF;
  IF private.v1_qr_sig(k.code_key, k.id, w) <> p[3] THEN RAISE EXCEPTION 'Mã QR không đúng. Quét lại mã ở quầy.'; END IF;
  RETURN k;
END $function$;

-- When the scanned code was on the counter screen. Call after v1_qr_check (the code is already valid).
CREATE OR REPLACE FUNCTION private.v1_qr_time(_code text) RETURNS timestamptz LANGUAGE sql STABLE SET search_path TO '' AS $$
  SELECT CASE WHEN w >= private.v1_qr_window(now()) - 2 THEN now() ELSE to_timestamp(w * 30) END
  FROM (SELECT split_part(_code, '.', 2)::bigint AS w) x
$$;
REVOKE ALL ON FUNCTION private.v1_qr_time(text) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION private.v1_qr_max_age_windows() FROM public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.brewsip_attendance_punch(_code text, _action text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE k public.kiosk_devices; me uuid; t timestamptz; nowvn timestamp; today date;
  o public.attendance_records; a public.schedule_assignments; r public.attendance_records;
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
    UPDATE public.attendance_records SET check_out_at=greatest(t, o.check_in_at), out_source='qr', out_device=k.id,
      updated_by=auth.uid(), updated_at=now()
    WHERE id=o.id RETURNING * INTO r;
  ELSE
    RAISE EXCEPTION 'Thao tác không hợp lệ';
  END IF;
  RETURN private.v1_att_json(r);
END $function$;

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
    'today', coalesce((SELECT jsonb_agg(jsonb_build_object('shift_name',a.shift_name,'start',to_char(a.start_time,'HH24:MI'),
        'end',to_char(a.end_time,'HH24:MI'),'done', EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id))
        ORDER BY a.start_time)
      FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id=a.week_id AND w.status='published'
      WHERE a.employee_id=me AND a.work_date=today AND a.store_id=k.store_id), '[]'::jsonb));
END $function$;

COMMIT;
