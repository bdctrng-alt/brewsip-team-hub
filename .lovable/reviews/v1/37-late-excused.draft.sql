-- 37: Đi muộn có phép / không phép (Owner 2026-12-20). In Lịch làm → Chấm công a manager (v1_sched_admin) marks a
-- check-in that is more than 10 minutes late as "Có phép" (excused: not counted as late in "Lấy từ chấm công QR") or
-- "Không phép" (unexcused: a violation with the home store's "Đi làm muộn" rule is filed ALREADY APPROVED, Owner chose
-- "Duyệt luôn, trừ điểm ngay"). Changing or clearing the mark rejects that violation ("hủy nếu bấm nhầm").
-- The two violation guards accept this only while the transaction-local setting brewsip.late_violation equals the
-- record id, which only brewsip_attendance_late sets (same pattern as brewsip.rehire in 25).
-- Rollback: 37-late-excused.rollback.draft.sql.
ALTER TABLE public.attendance_records
  ADD COLUMN IF NOT EXISTS late_status text CHECK (late_status IN ('excused', 'unexcused')),
  ADD COLUMN IF NOT EXISTS late_reason text,
  ADD COLUMN IF NOT EXISTS late_by uuid,
  ADD COLUMN IF NOT EXISTS late_at timestamptz,
  ADD COLUMN IF NOT EXISTS late_violation_id uuid REFERENCES public.violation_records(id);

CREATE OR REPLACE FUNCTION public.guard_violation_record()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  uid uuid := auth.uid();
  is_mgr boolean;
BEGIN
  PERFORM private.assert_active_writer(TG_TABLE_NAME, TG_OP);
  IF uid IS NULL THEN
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.employees e
      WHERE e.id = NEW.employee_id AND e.store_id = NEW.store_id
    ) THEN
      RAISE EXCEPTION 'Nhân viên không thuộc cửa hàng này';
    END IF;
    -- SQL 37: "Đi muộn không phép" files an already-approved record (Owner decision 2026-12-20).
    IF coalesce(current_setting('brewsip.late_violation', true), '') = NEW.id::text THEN
      NEW.status := 'approved';
      NEW.approved_by := uid;
      NEW.approved_at := now();
      NEW.reported_by := uid;
      NEW.employee_explanation := NULL;
      RETURN NEW;
    END IF;
    NEW.status := 'pending';
    NEW.approved_by := NULL;
    NEW.approved_at := NULL;
    NEW.reported_by := uid;
    NEW.employee_explanation := NULL;
    RETURN NEW;
  END IF;

  IF TG_OP = 'DELETE' THEN
    IF OLD.status = 'approved' THEN
      RAISE EXCEPTION 'Không thể xóa biên bản đã duyệt';
    END IF;
    RETURN OLD;
  END IF;

  is_mgr := private.has_store_role(OLD.store_id, ARRAY['manager']::public.app_role[]
  );

  IF NOT is_mgr THEN
    IF OLD.status <> 'pending'
       OR NOT private.is_own_employee(OLD.employee_id) THEN
      RAISE EXCEPTION 'Không có quyền sửa biên bản này';
    END IF;
    IF (to_jsonb(NEW) - 'employee_explanation' - 'updated_at')
       <> (to_jsonb(OLD) - 'employee_explanation' - 'updated_at') THEN
      RAISE EXCEPTION 'Nhân viên chỉ được gửi giải trình';
    END IF;
    NEW.updated_at := now();
    RETURN NEW;
  END IF;

  IF OLD.status = 'approved' AND NOT private.is_owner() AND coalesce(current_setting('brewsip.late_violation', true), '') <> OLD.id::text THEN
    RAISE EXCEPTION 'Biên bản đã duyệt chỉ chủ thương hiệu được điều chỉnh';
  END IF;
  IF NEW.store_id <> OLD.store_id
     OR NEW.employee_id <> OLD.employee_id
     OR NEW.reported_by IS DISTINCT FROM OLD.reported_by THEN
    RAISE EXCEPTION 'Không được đổi nhân viên, cửa hàng hoặc người lập';
  END IF;
  IF NEW.status = 'approved' AND OLD.status <> 'approved' THEN
    NEW.approved_by := uid;
    NEW.approved_at := now();
  ELSIF NEW.status <> 'approved' THEN
    NEW.approved_by := NULL;
    NEW.approved_at := NULL;
  ELSE
    NEW.approved_by := OLD.approved_by;
    NEW.approved_at := OLD.approved_at;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION private.v1_guard_violation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r public.violation_rules%ROWTYPE;
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Violation history cannot be deleted'; END IF;
 IF NOT private.v1_store_active(NEW.store_id) THEN RAISE EXCEPTION 'Inactive store or account'; END IF;
 IF TG_OP='INSERT' THEN
  IF NOT private.has_store_role(NEW.store_id,ARRAY['manager','shift_leader']::public.app_role[]) THEN RAISE EXCEPTION 'Report permission required'; END IF;
  IF private.v1_employee_rank(NEW.employee_id) > private.v1_my_rank(NEW.store_id) THEN RAISE EXCEPTION 'Cấp dưới không được lập biên bản vi phạm đối với cấp trên'; END IF;
  SELECT * INTO r FROM public.violation_rules WHERE id=NEW.violation_rule_id AND active AND (store_id IS NULL OR store_id=NEW.store_id) FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Rule is inactive or belongs to another store'; END IF;
  NEW.rule_snapshot:=jsonb_build_object('violation_code',r.violation_code,'violation_name',r.violation_name,'category',r.category,'severity',r.severity,'point_deduction',r.point_deduction);
  NEW.decision_reason:=CASE WHEN coalesce(current_setting('brewsip.late_violation', true), '') = NEW.id::text THEN NEW.decision_reason ELSE NULL END;
 ELSE
  -- SQL 37: undo of a late-check-in violation (approved -> rejected), only through brewsip_attendance_late.
  IF coalesce(current_setting('brewsip.late_violation', true), '') = OLD.id::text THEN
   IF NOT (OLD.status='approved' AND NEW.status='rejected') OR NEW.rule_snapshot IS DISTINCT FROM OLD.rule_snapshot
      OR NEW.violation_rule_id<>OLD.violation_rule_id OR NEW.incident_date<>OLD.incident_date
      OR NEW.description IS DISTINCT FROM OLD.description OR NEW.evidence_urls IS DISTINCT FROM OLD.evidence_urls
      OR length(btrim(coalesce(NEW.decision_reason,'')))=0 THEN
    RAISE EXCEPTION 'Invalid late-violation undo';
   END IF;
   RETURN NEW;
  END IF;
  IF OLD.status<>'pending' THEN RAISE EXCEPTION 'Processed violation is immutable'; END IF;
  IF NEW.rule_snapshot IS DISTINCT FROM OLD.rule_snapshot OR NEW.violation_rule_id<>OLD.violation_rule_id OR NEW.incident_date<>OLD.incident_date OR NEW.description IS DISTINCT FROM OLD.description OR NEW.evidence_urls IS DISTINCT FROM OLD.evidence_urls THEN RAISE EXCEPTION 'Report facts and snapshot are immutable'; END IF;
  IF NEW.employee_explanation IS DISTINCT FROM OLD.employee_explanation AND NOT private.is_own_employee(OLD.employee_id) THEN RAISE EXCEPTION 'Only affected employee may explain'; END IF;
  IF NEW.status<>OLD.status THEN
   IF NOT (private.is_owner() OR private.v1_role_exact(OLD.store_id,ARRAY['manager']::public.app_role[]) OR private.v1_can_approve(OLD.store_id)) THEN RAISE EXCEPTION 'Cần Quản lý, Owner hoặc người được ủy quyền để duyệt biên bản'; END IF;
   IF OLD.reported_by = auth.uid() AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt biên bản do chính mình lập'; END IF;
   IF NEW.status::text NOT IN ('approved','rejected') OR length(btrim(coalesce(NEW.decision_reason,'')))=0 THEN RAISE EXCEPTION 'Manager permission and decision reason required'; END IF;
  ELSIF NEW.decision_reason IS DISTINCT FROM OLD.decision_reason THEN RAISE EXCEPTION 'Reason may change only with decision'; END IF;
 END IF;
 RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION private.v1_att_json(r attendance_records)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT jsonb_build_object('id', r.id, 'store_id', r.store_id, 'employee_id', r.employee_id, 'date', r.work_date, 'assignment_id', r.assignment_id,
    'shift_name', r.shift_name, 'start', to_char(r.sched_start,'HH24:MI'), 'end', to_char(r.sched_end,'HH24:MI'),
    'check_in', r.check_in_at, 'check_out', r.check_out_at, 'in_source', r.in_source, 'out_source', r.out_source,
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

CREATE OR REPLACE FUNCTION public.brewsip_timesheet_from_attendance(_store uuid, _month text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE d0 date; d1 date;
BEGIN
  IF NOT private.v1_sched_admin(_store) THEN RAISE EXCEPTION 'Chỉ Quản lý trở lên xem được bảng công' USING ERRCODE='42501'; END IF;
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  d0 := to_date(_month || '-01', 'YYYY-MM-DD'); d1 := (d0 + interval '1 month')::date - 1;
  RETURN coalesce((
    WITH ppl AS (
      SELECT e.id FROM public.employees e WHERE private.v1_works_at(e.id, _store)
      UNION SELECT r.employee_id FROM public.attendance_records r WHERE r.store_id=_store AND r.work_date BETWEEN d0 AND d1
    ), rec AS (
      SELECT r.employee_id, sum(private.v1_att_minutes(r)) AS mins, sum(r.ot_minutes) AS ot,
        count(*) FILTER (WHERE private.v1_att_late(r) > 10 AND r.late_status IS DISTINCT FROM 'excused') AS late_n,
        coalesce(sum(private.v1_att_late(r)) FILTER (WHERE private.v1_att_late(r) > 10 AND r.late_status IS DISTINCT FROM 'excused'), 0) AS late_m,
        count(*) FILTER (WHERE r.check_out_at IS NULL AND r.sched_end IS NOT NULL AND now() > private.v1_vn_ts(r.work_date, r.sched_end)) AS forgot,
        count(*) AS n
      FROM public.attendance_records r WHERE r.store_id=_store AND r.work_date BETWEEN d0 AND d1 AND r.check_in_at IS NOT NULL
      GROUP BY r.employee_id
    ), sch AS (
      SELECT a.employee_id,
        count(*) AS shifts,
        count(*) FILTER (WHERE a.leave_reason IS NULL AND now() >= private.v1_vn_ts(a.work_date, a.end_time)
          AND NOT EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id AND r.check_in_at IS NOT NULL)) AS absent,
        count(DISTINCT a.work_date) FILTER (WHERE a.leave_reason IS NOT NULL) AS leave_days
      FROM public.schedule_assignments a JOIN public.schedule_weeks w ON w.id=a.week_id AND w.status='published'
      WHERE a.store_id=_store AND a.work_date BETWEEN d0 AND d1
      GROUP BY a.employee_id
    )
    SELECT jsonb_agg(jsonb_build_object('employee_id', p.id, 'full_name', e.full_name,
        'hours', round(coalesce(rec.mins,0) / 60.0, 2), 'ot_hours', round(coalesce(rec.ot,0) / 60.0, 2),
        'late_count', coalesce(rec.late_n,0), 'late_minutes', coalesce(rec.late_m,0),
        'unexcused_absences', coalesce(sch.absent,0), 'approved_leave_days', coalesce(sch.leave_days,0),
        'forgot_out', coalesce(rec.forgot,0), 'records', coalesce(rec.n,0), 'shifts', coalesce(sch.shifts,0))
      ORDER BY e.full_name)
    FROM ppl p JOIN public.employees e ON e.id=p.id
    LEFT JOIN rec ON rec.employee_id=p.id LEFT JOIN sch ON sch.employee_id=p.id
  ), '[]'::jsonb);
END $function$;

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
    SELECT * INTO rule FROM public.violation_rules v
     WHERE v.active AND (v.store_id = e.store_id OR v.store_id IS NULL) AND lower(v.violation_name) LIKE '%muộn%'
     ORDER BY (v.store_id IS NULL), v.violation_code LIMIT 1;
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
