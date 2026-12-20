-- Rollback for 37: restore the four functions, drop the RPC and the late_* columns (marks are lost; violations stay).
DROP FUNCTION IF EXISTS public.brewsip_attendance_late(uuid, text, text);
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

  IF OLD.status = 'approved' AND NOT private.is_owner() THEN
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
  NEW.decision_reason:=NULL;
 ELSE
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
        count(*) FILTER (WHERE private.v1_att_late(r) > 10) AS late_n,
        coalesce(sum(private.v1_att_late(r)) FILTER (WHERE private.v1_att_late(r) > 10), 0) AS late_m,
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

ALTER TABLE public.attendance_records DROP COLUMN IF EXISTS late_violation_id, DROP COLUMN IF EXISTS late_at, DROP COLUMN IF EXISTS late_by, DROP COLUMN IF EXISTS late_reason, DROP COLUMN IF EXISTS late_status;
