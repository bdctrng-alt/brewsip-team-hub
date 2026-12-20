-- 38: late points by minutes (Owner 2026-12-20, table: 11–15 phút −3, 16–30 −5, 31–60 −8, trên 60 −15; up to 10 minutes
-- is not late). Tiers are ordinary violation rules per store, editable in Vi phạm → Quy định: the minutes come from the
-- rule NAME ("Đi muộn 11–15 phút", "Đi muộn trên 60 phút"), the points from its point value.
-- private.v1_late_tier_match(name, minutes) reads the range; brewsip_attendance_late (37) picks the matching tier rule,
-- falling back to a plain "Đi làm muộn" rule. Seeds the 4 tier rules in every active store that has none yet
-- (rule versions are logged as the Owner account). Rollback: 38-late-tiers.rollback.draft.sql.
CREATE OR REPLACE FUNCTION private.v1_late_tier_match(_name text, _minutes integer)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  SELECT CASE
    WHEN m1 IS NOT NULL THEN _minutes BETWEEN m1[1]::int AND m1[2]::int
    WHEN m2 IS NOT NULL THEN _minutes > m2[1]::int
    ELSE false END
  FROM (SELECT regexp_match(lower(coalesce(_name, '')), 'muộn\s*(\d+)\s*[-–—]\s*(\d+)\s*phút') AS m1,
               regexp_match(lower(coalesce(_name, '')), 'muộn\s*trên\s*(\d+)\s*phút') AS m2) x
$function$;
REVOKE ALL ON FUNCTION private.v1_late_tier_match(text, integer) FROM PUBLIC;

CREATE OR REPLACE FUNCTION public.brewsip_attendance_late(_record uuid, _status text, _reason text DEFAULT '')
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r public.attendance_records; e public.employees; rule public.violation_rules; vid uuid; late int; why text;
BEGIN
  SELECT * INTO r FROM public.attendance_records WHERE id = _record FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy lần chấm công này'; END IF;
  IF NOT private.v1_sched_admin(r.store_id) THEN
    RAISE EXCEPTION 'Chỉ Quản lý trở lên được đánh dấu đi muộn' USING ERRCODE = '42501';
  END IF;
  IF _status NOT IN ('excused', 'unexcused', 'clear') THEN RAISE EXCEPTION 'Lựa chọn không hợp lệ'; END IF;
  why := nullif(btrim(coalesce(_reason, '')), '');
  IF length(coalesce(why, '')) > 500 THEN RAISE EXCEPTION 'Lý do tối đa 500 ký tự'; END IF;
  late := private.v1_att_late(r);
  IF _status <> 'clear' AND late <= 10 THEN RAISE EXCEPTION 'Lần chấm công này không đi muộn quá 10 phút'; END IF;
  IF _status = r.late_status THEN RETURN private.v1_att_json(r); END IF;
  -- Changing or clearing the mark cancels the violation created by an earlier "Không phép".
  IF r.late_violation_id IS NOT NULL THEN
    PERFORM set_config('brewsip.late_violation', r.late_violation_id::text, true);
    UPDATE public.violation_records SET status = 'rejected',
      decision_reason = 'Hủy: quản lý đổi đánh giá đi muộn' || coalesce(' (' || why || ')', '')
    WHERE id = r.late_violation_id AND status = 'approved';
    PERFORM set_config('brewsip.late_violation', '', true);
  END IF;
  IF _status = 'unexcused' THEN
    SELECT * INTO e FROM public.employees WHERE id = r.employee_id;
    -- The violation belongs to the person's home store and uses that store's "Đi làm muộn" rule.
    -- SQL 38: first the tier rule whose name covers the minutes ("Đi muộn 11–15 phút", "Đi muộn trên 60 phút"),
    -- else a plain "Đi làm muộn" rule without numbers.
    SELECT * INTO rule FROM public.violation_rules v
     WHERE v.active AND (v.store_id = e.store_id OR v.store_id IS NULL) AND private.v1_late_tier_match(v.violation_name, late)
     ORDER BY (v.store_id IS NULL), v.violation_code LIMIT 1;
    IF NOT FOUND THEN
      SELECT * INTO rule FROM public.violation_rules v
       WHERE v.active AND (v.store_id = e.store_id OR v.store_id IS NULL) AND lower(v.violation_name) LIKE '%muộn%'
         AND v.violation_name !~ '[0-9]'
       ORDER BY (v.store_id IS NULL), v.violation_code LIMIT 1;
    END IF;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Cửa hàng chính của nhân viên này chưa có lỗi "Đi làm muộn". Vào Vi phạm → Quy định để thêm.';
    END IF;
    vid := gen_random_uuid();
    PERFORM set_config('brewsip.late_violation', vid::text, true);
    INSERT INTO public.violation_records(id, employee_id, store_id, violation_rule_id, incident_date, description, evidence_urls, decision_reason)
    VALUES (vid, e.id, e.store_id, rule.id, r.work_date,
      format('Đi muộn %s phút, không phép: %s, vào lúc %s (ca bắt đầu %s).', late, coalesce(r.shift_name, 'ca làm'),
        to_char(r.check_in_at AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI'), to_char(r.sched_start, 'HH24:MI'))
        || coalesce(' Ghi chú: ' || why, ''),
      ARRAY[]::text[], 'Tự duyệt khi quản lý đánh dấu đi muộn không phép');
    PERFORM set_config('brewsip.late_violation', '', true);
  END IF;
  UPDATE public.attendance_records SET
    late_status = CASE WHEN _status = 'clear' THEN NULL ELSE _status END,
    late_reason = CASE WHEN _status = 'clear' THEN NULL ELSE why END,
    late_by = CASE WHEN _status = 'clear' THEN NULL ELSE auth.uid() END,
    late_at = CASE WHEN _status = 'clear' THEN NULL ELSE now() END,
    late_violation_id = vid,
    updated_at = now()
  WHERE id = r.id RETURNING * INTO r;
  RETURN private.v1_att_json(r);
END
$function$;
REVOKE ALL ON FUNCTION public.brewsip_attendance_late(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_attendance_late(uuid, text, text) TO authenticated;

DO $seed$
DECLARE owner uuid; s record; t record;
BEGIN
  SELECT user_id INTO owner FROM public.user_roles WHERE role = 'owner' ORDER BY user_id LIMIT 1;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', owner, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', owner::text, true);
  FOR s IN SELECT id FROM public.stores WHERE is_active LOOP
    IF EXISTS (SELECT 1 FROM public.violation_rules v WHERE v.store_id = s.id AND v.active
               AND (private.v1_late_tier_match(v.violation_name, 11) OR private.v1_late_tier_match(v.violation_name, 61))) THEN
      CONTINUE;
    END IF;
    FOR t IN SELECT * FROM (VALUES ('Đi muộn 11–15 phút', 3, 'V1'), ('Đi muộn 16–30 phút', 5, 'V1'),
                                   ('Đi muộn 31–60 phút', 8, 'V2'), ('Đi muộn trên 60 phút', 15, 'V2')) AS x(name, pts, sev) LOOP
      INSERT INTO public.violation_rules(violation_name, description, category, severity, point_deduction, store_id, active)
      VALUES (t.name, t.name || ' sau giờ bắt đầu ca (quản lý bấm "Không phép" ở Lịch làm → Chấm công)', 'Chuyên cần',
              t.sev::public.violation_severity, t.pts, s.id, true);
    END LOOP;
  END LOOP;
  PERFORM set_config('request.jwt.claims', '', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
END
$seed$;
