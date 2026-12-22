-- 51 — Về sớm (Owner 2026-12-22: "nhân viên về sớm lương chỉ tính đến lúc ra, cấp quản lý trở lên được thông báo cho
-- phép hoặc không cho phép, không cho phép thì tính vi phạm, nhân viên checkout về sớm cần nhập lí do mới được checkout").
-- Built on 50 (Staging migration v1_49_ot_note_required). Pay is unchanged (paid time already stops at Ra ca).
-- * private.v1_att_early(r) / v1_att_early_at(r, t): minutes between Ra ca and the shift end (scheduled records).
-- * Ra ca more than 10 minutes (v1_ot_auto_max) before the shift end needs the reason, saved in early_note.
-- * brewsip_attendance_early(record, status, reason): Quản lý trở lên (v1_sched_admin) mark "Cho phép" (excused) or
--   "Không cho phép" (unexcused = an already-approved violation with the home store's "Về sớm" tier rule, same tiers as
--   late: 11–15 −3, 16–30 −5, 31–60 −8, trên 60 −15; seeded per store, editable in Vi phạm → Quy định). Changing or
--   clearing the mark rejects that violation (same mechanism and guard setting as late, SQL 37).
-- * Hủy trừ điểm (42) on that violation marks the early leave "Cho phép".
-- * "Việc cần bạn duyệt" (44) counts unmarked early leaves. v1_att_json and scan return the new fields.
-- Rollback: 51-early-leave.rollback.draft.sql.
ALTER TABLE public.attendance_records
  ADD COLUMN IF NOT EXISTS early_note text,
  ADD COLUMN IF NOT EXISTS early_note_at timestamptz,
  ADD COLUMN IF NOT EXISTS early_status text CHECK (early_status IN ('excused', 'unexcused')),
  ADD COLUMN IF NOT EXISTS early_reason text,
  ADD COLUMN IF NOT EXISTS early_by uuid,
  ADD COLUMN IF NOT EXISTS early_at timestamptz,
  ADD COLUMN IF NOT EXISTS early_violation_id uuid REFERENCES public.violation_records(id);

CREATE OR REPLACE FUNCTION private.v1_att_early_at(o public.attendance_records, t timestamptz)
 RETURNS integer
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT CASE WHEN o.assignment_id IS NULL OR o.sched_end IS NULL OR o.check_in_at IS NULL OR t IS NULL THEN 0
    ELSE greatest(0, round(extract(epoch FROM private.v1_vn_ts(o.work_date, o.sched_end) - greatest(t, o.check_in_at)) / 60)::int) END
$function$;
CREATE OR REPLACE FUNCTION private.v1_att_early(r public.attendance_records)
 RETURNS integer
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT CASE WHEN r.check_out_at IS NULL THEN 0 ELSE private.v1_att_early_at(r, r.check_out_at) END
$function$;
REVOKE ALL ON FUNCTION private.v1_att_early_at(public.attendance_records, timestamptz) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_att_early(public.attendance_records) FROM PUBLIC;

CREATE OR REPLACE FUNCTION private.v1_early_tier_match(_name text, _minutes integer)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  SELECT CASE
    WHEN m1 IS NOT NULL THEN _minutes BETWEEN m1[1]::int AND m1[2]::int
    WHEN m2 IS NOT NULL THEN _minutes > m2[1]::int
    ELSE false END
  FROM (SELECT regexp_match(lower(coalesce(_name, '')), 'sớm\s*(\d+)\s*[-–—]\s*(\d+)\s*phút') AS m1,
               regexp_match(lower(coalesce(_name, '')), 'sớm\s*trên\s*(\d+)\s*phút') AS m2) x
$function$;
REVOKE ALL ON FUNCTION private.v1_early_tier_match(text, integer) FROM PUBLIC;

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
    'early_minutes', private.v1_att_early(r),
    'early', private.v1_att_early(r) > private.v1_ot_auto_max(),
    'early_note', r.early_note, 'early_note_at', r.early_note_at,
    'early_status', r.early_status, 'early_reason', r.early_reason, 'early_at', r.early_at,
    'early_by_name', CASE WHEN r.early_by IS NULL THEN NULL ELSE private.v1_person_label(r.early_by) END,
    'early_violation_id', r.early_violation_id,
    'paid_minutes', private.v1_att_minutes(r),
    'ot_minutes', private.v1_att_ot(r), 'ot_auto', r.ot_reason IS NULL AND private.v1_att_ot(r) > 0, 'ot_reason', r.ot_reason,
    'ot_note', r.ot_note, 'ot_note_at', r.ot_note_at,
    'forgot_out', r.check_out_at IS NULL AND r.sched_end IS NOT NULL AND now() > private.v1_vn_ts(r.work_date, r.sched_end),
    'corrections', coalesce((SELECT jsonb_agg(jsonb_build_object('old_in',c.old_in,'old_out',c.old_out,'new_in',c.new_in,'new_out',c.new_out,
        'reason',c.reason,'by',c.corrected_by,'at',c.corrected_at) ORDER BY c.corrected_at)
        FROM public.attendance_corrections c WHERE c.record_id = r.id), '[]'::jsonb))
$function$;

CREATE OR REPLACE FUNCTION private.v1_att_punch(_code text, _action text, _note text, _require_note boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE k public.kiosk_devices; me uuid; t timestamptz; nowvn timestamp; today date;
  o public.attendance_records; a public.schedule_assignments; r public.attendance_records;
  n text := nullif(btrim(coalesce(_note, '')), '');
  outside int; early int;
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
    outside := private.v1_att_outside_at(o, t);
    early := private.v1_att_early_at(o, t);
    -- 51: leaving more than 10 minutes before the shift end needs the reason too.
    IF _require_note AND n IS NULL AND early > private.v1_ot_auto_max() THEN
      RAISE EXCEPTION 'Bạn về sớm % phút so với giờ hết ca. Ghi lý do rồi bấm Ra ca.', early;
    END IF;
    -- 50: more than 10 minutes outside the shift needs the staff member's reason.
    IF _require_note AND n IS NULL AND outside > private.v1_ot_auto_max() THEN
      RAISE EXCEPTION 'Bạn làm ngoài giờ ca quá % phút. Ghi lý do rồi bấm Ra ca.', private.v1_ot_auto_max();
    END IF;
    IF n IS NOT NULL AND length(n) > 500 THEN RAISE EXCEPTION 'Lý do tối đa 500 ký tự'; END IF;
    UPDATE public.attendance_records SET check_out_at=greatest(t, o.check_in_at), out_source='qr', out_device=k.id,
      ot_note=CASE WHEN n IS NOT NULL AND ot_reason IS NULL AND (early <= private.v1_ot_auto_max() OR outside > private.v1_ot_auto_max()) THEN n ELSE ot_note END,
      ot_note_at=CASE WHEN n IS NOT NULL AND ot_reason IS NULL AND (early <= private.v1_ot_auto_max() OR outside > private.v1_ot_auto_max()) THEN now() ELSE ot_note_at END,
      early_note=CASE WHEN n IS NOT NULL AND early > private.v1_ot_auto_max() THEN n ELSE early_note END,
      early_note_at=CASE WHEN n IS NOT NULL AND early > private.v1_ot_auto_max() THEN now() ELSE early_note_at END,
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
    'out_outside', CASE WHEN o.id IS NULL THEN 0 ELSE private.v1_att_outside_at(o, private.v1_qr_time(_code)) END,
    'out_early', CASE WHEN o.id IS NULL THEN 0 ELSE private.v1_att_early_at(o, private.v1_qr_time(_code)) END,
    'note_after', private.v1_ot_auto_max(),
    'today', coalesce((SELECT jsonb_agg(jsonb_build_object('shift_name',a.shift_name,'start',to_char(a.start_time,'HH24:MI'),
        'end',to_char(a.end_time,'HH24:MI'),'done', EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id))
        ORDER BY a.start_time)
      FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id=a.week_id AND w.status='published'
      WHERE a.employee_id=me AND a.work_date=today AND a.store_id=k.store_id), '[]'::jsonb));
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_attendance_early(_record uuid, _status text, _reason text DEFAULT '')
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r public.attendance_records; e public.employees; rule public.violation_rules; vid uuid; early int; why text;
BEGIN
  SELECT * INTO r FROM public.attendance_records WHERE id = _record FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy lần chấm công này'; END IF;
  IF NOT private.v1_sched_admin(r.store_id) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được cho phép / không cho phép về sớm' USING ERRCODE = '42501';
  END IF;
  IF _status NOT IN ('excused', 'unexcused', 'clear') THEN RAISE EXCEPTION 'Lựa chọn không hợp lệ'; END IF;
  why := nullif(btrim(coalesce(_reason, '')), '');
  IF length(coalesce(why, '')) > 500 THEN RAISE EXCEPTION 'Lý do tối đa 500 ký tự'; END IF;
  early := private.v1_att_early(r);
  IF _status <> 'clear' AND early <= private.v1_ot_auto_max() THEN
    RAISE EXCEPTION 'Lần chấm công này không về sớm quá % phút', private.v1_ot_auto_max();
  END IF;
  IF _status = r.early_status THEN RETURN private.v1_att_json(r); END IF;
  -- Changing or clearing the mark cancels the violation created by an earlier "Không cho phép".
  IF r.early_violation_id IS NOT NULL THEN
    PERFORM set_config('brewsip.late_violation', r.early_violation_id::text, true);
    UPDATE public.violation_records SET status = 'rejected',
      decision_reason = 'Hủy: quản lý đổi đánh giá về sớm' || coalesce(' (' || why || ')', '')
    WHERE id = r.early_violation_id AND status = 'approved';
    PERFORM set_config('brewsip.late_violation', '', true);
  END IF;
  IF _status = 'unexcused' THEN
    SELECT * INTO e FROM public.employees WHERE id = r.employee_id;
    -- Home store's "Về sớm" tier rule covering the minutes, else a plain "Về sớm" rule without numbers.
    SELECT * INTO rule FROM public.violation_rules v
     WHERE v.active AND (v.store_id = e.store_id OR v.store_id IS NULL) AND private.v1_early_tier_match(v.violation_name, early)
     ORDER BY (v.store_id IS NULL), v.violation_code LIMIT 1;
    IF NOT FOUND THEN
      SELECT * INTO rule FROM public.violation_rules v
       WHERE v.active AND (v.store_id = e.store_id OR v.store_id IS NULL) AND lower(v.violation_name) LIKE '%về sớm%'
         AND v.violation_name !~ '[0-9]'
       ORDER BY (v.store_id IS NULL), v.violation_code LIMIT 1;
    END IF;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Cửa hàng chính của nhân viên này chưa có lỗi "Về sớm". Vào Vi phạm → Quy định để thêm.';
    END IF;
    vid := gen_random_uuid();
    PERFORM set_config('brewsip.late_violation', vid::text, true);
    INSERT INTO public.violation_records(id, employee_id, store_id, violation_rule_id, incident_date, description, evidence_urls, decision_reason)
    VALUES (vid, e.id, e.store_id, rule.id, r.work_date,
      format('Về sớm %s phút, không cho phép: %s, ra lúc %s (ca hết %s).', early, coalesce(r.shift_name, 'ca làm'),
        to_char(r.check_out_at AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI'), to_char(r.sched_end, 'HH24:MI'))
        || coalesce(' Lý do nhân viên: ' || r.early_note || '.', '') || coalesce(' Ghi chú: ' || why, ''),
      ARRAY[]::text[], 'Tự duyệt khi quản lý không cho phép về sớm');
    PERFORM set_config('brewsip.late_violation', '', true);
  END IF;
  UPDATE public.attendance_records SET
    early_status = CASE WHEN _status = 'clear' THEN NULL ELSE _status END,
    early_reason = CASE WHEN _status = 'clear' THEN NULL ELSE why END,
    early_by = CASE WHEN _status = 'clear' THEN NULL ELSE auth.uid() END,
    early_at = CASE WHEN _status = 'clear' THEN NULL ELSE now() END,
    early_violation_id = vid,
    updated_at = now()
  WHERE id = r.id RETURNING * INTO r;
  RETURN private.v1_att_json(r);
END
$function$;
REVOKE ALL ON FUNCTION public.brewsip_attendance_early(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_attendance_early(uuid, text, text) TO authenticated;

-- Hủy trừ điểm (42) on an early-leave violation marks it "Cho phép"; and "Việc cần bạn duyệt" (44) counts unmarked ones.
-- Both are the current bodies with one added statement / condition (checked: each replace must change the body).
DO $patch$
DECLARE d text; d2 text;
BEGIN
  d := pg_get_functiondef('public.brewsip_violation_cancel(uuid,text,timestamptz)'::regprocedure);
  d2 := replace(d, E' WHERE late_violation_id=v.id AND late_status=''unexcused'';\n',
    E' WHERE late_violation_id=v.id AND late_status=''unexcused'';\n UPDATE public.attendance_records SET early_status=''excused'',\n   early_reason=left(''Chấp nhận giải trình: '' || why, 500), early_by=auth.uid(), early_at=now(), updated_at=now()\n WHERE early_violation_id=v.id AND early_status=''unexcused'';\n');
  IF d2 = d THEN RAISE EXCEPTION '51: brewsip_violation_cancel body not as expected'; END IF;
  EXECUTE d2;
  d := pg_get_functiondef('public.brewsip_approval_inbox()'::regprocedure);
  d2 := replace(d, E'(r.assignment_id IS NOT NULL AND coalesce((x.j->>''late'')::boolean, false) AND r.late_status IS NULL)\n',
    E'(r.assignment_id IS NOT NULL AND coalesce((x.j->>''late'')::boolean, false) AND r.late_status IS NULL)\n             OR (r.assignment_id IS NOT NULL AND coalesce((x.j->>''early'')::boolean, false) AND r.early_status IS NULL)\n');
  IF d2 = d THEN RAISE EXCEPTION '51: brewsip_approval_inbox body not as expected'; END IF;
  EXECUTE d2;
END
$patch$;

-- Seed the 4 "Về sớm" tier rules in every active store that has none (same points as late; logged as the Owner).
DO $seed$
DECLARE owner uuid; s record; t record;
BEGIN
  SELECT user_id INTO owner FROM public.user_roles WHERE role = 'owner' ORDER BY user_id LIMIT 1;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', owner, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', owner::text, true);
  FOR s IN SELECT id FROM public.stores WHERE is_active LOOP
    IF EXISTS (SELECT 1 FROM public.violation_rules v WHERE v.store_id = s.id AND v.active
               AND (private.v1_early_tier_match(v.violation_name, 11) OR private.v1_early_tier_match(v.violation_name, 61))) THEN
      CONTINUE;
    END IF;
    FOR t IN SELECT * FROM (VALUES ('Về sớm 11–15 phút', 3, 'V1'), ('Về sớm 16–30 phút', 5, 'V1'),
                                   ('Về sớm 31–60 phút', 8, 'V2'), ('Về sớm trên 60 phút', 15, 'V2')) AS x(name, pts, sev) LOOP
      INSERT INTO public.violation_rules(violation_name, description, category, severity, point_deduction, store_id, active)
      VALUES (t.name, t.name || ' trước giờ hết ca (quản lý bấm "Không cho phép" ở Lịch làm → Chấm công)', 'Chuyên cần',
              t.sev::public.violation_severity, t.pts, s.id, true);
    END LOOP;
  END LOOP;
  PERFORM set_config('request.jwt.claims', '', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
END
$seed$;
