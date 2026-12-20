-- 42: Violation explanations after approval + "Hủy trừ điểm" (Owner decision 2026-12-20, "Làm giải trình").
-- * Staff may explain (or change their explanation) while the record is Chờ duyệt, and for 3 days after it is
--   approved (approved_at + 3 days). Late-check-in "Không phép" violations are approved at once, so this is the
--   only way staff can answer them.
-- * Quản lý / Owner / delegated approver may cancel an APPROVED record that has an explanation
--   (approved -> rejected, reason required, "Hủy trừ điểm: ..."). Not the person who filed it (except Owner),
--   not the violator themself (except Owner), not when that month's bonus sheet is submitted/approved.
--   If the record came from "Đi muộn không phép", the attendance mark becomes "Có phép".
-- * brewsip_violation_notice(): own records still open for explanation + approved records explained after
--   approval that this person may cancel (for the banner).
-- Both guards get a one-shot session flag (same pattern as SQL 37 brewsip.late_violation).

CREATE OR REPLACE FUNCTION private.v1_explain_days() RETURNS integer
LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$ SELECT 3 $$;

CREATE OR REPLACE FUNCTION private.v1_viol_can_decide(_store uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT private.v1_store_active(_store) AND (private.is_owner()
    OR private.v1_role_exact(_store, ARRAY['manager']::public.app_role[])
    OR private.v1_can_approve(_store))
$$;

-- Phase 1 guard: let the flagged explanation / cancel through on an approved record.
CREATE OR REPLACE FUNCTION public.guard_violation_record()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  uid uuid := auth.uid();
  is_mgr boolean;
  flag_explain boolean;
  flag_cancel boolean;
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

  -- SQL 42: one-shot flags set only by brewsip_explain_violation / brewsip_violation_cancel.
  flag_explain := coalesce(current_setting('brewsip.violation_explain', true), '') = OLD.id::text;
  flag_cancel := coalesce(current_setting('brewsip.violation_cancel', true), '') = OLD.id::text;

  is_mgr := private.has_store_role(OLD.store_id, ARRAY['manager']::public.app_role[]
  );

  IF NOT is_mgr THEN
    IF NOT (OLD.status = 'pending' OR flag_explain OR flag_cancel)
       OR (NOT flag_cancel AND NOT private.is_own_employee(OLD.employee_id)) THEN
      RAISE EXCEPTION 'Không có quyền sửa biên bản này';
    END IF;
    IF NOT flag_cancel AND (to_jsonb(NEW) - 'employee_explanation' - 'updated_at')
       <> (to_jsonb(OLD) - 'employee_explanation' - 'updated_at') THEN
      RAISE EXCEPTION 'Nhân viên chỉ được gửi giải trình';
    END IF;
    IF flag_cancel THEN
      NEW.approved_by := NULL;
      NEW.approved_at := NULL;
    END IF;
    NEW.updated_at := now();
    RETURN NEW;
  END IF;

  IF OLD.status = 'approved' AND NOT private.is_owner()
     AND coalesce(current_setting('brewsip.late_violation', true), '') <> OLD.id::text
     AND NOT flag_explain AND NOT flag_cancel THEN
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

-- V1 guard: flagged explanation may only change the explanation; flagged cancel only approved -> rejected.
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
  -- SQL 42: explanation on an approved record, only through brewsip_explain_violation.
  IF coalesce(current_setting('brewsip.violation_explain', true), '') = OLD.id::text THEN
   IF NOT private.is_own_employee(OLD.employee_id) OR OLD.status::text NOT IN ('pending','approved')
      OR NEW.status<>OLD.status OR NEW.decision_reason IS DISTINCT FROM OLD.decision_reason
      OR NEW.rule_snapshot IS DISTINCT FROM OLD.rule_snapshot OR NEW.violation_rule_id<>OLD.violation_rule_id
      OR NEW.incident_date<>OLD.incident_date OR NEW.description IS DISTINCT FROM OLD.description
      OR NEW.evidence_urls IS DISTINCT FROM OLD.evidence_urls THEN
    RAISE EXCEPTION 'Invalid explanation';
   END IF;
   RETURN NEW;
  END IF;
  -- SQL 42: "Hủy trừ điểm" (approved -> rejected), only through brewsip_violation_cancel.
  IF coalesce(current_setting('brewsip.violation_cancel', true), '') = OLD.id::text THEN
   IF NOT (OLD.status='approved' AND NEW.status='rejected') OR NEW.rule_snapshot IS DISTINCT FROM OLD.rule_snapshot
      OR NEW.violation_rule_id<>OLD.violation_rule_id OR NEW.incident_date<>OLD.incident_date
      OR NEW.description IS DISTINCT FROM OLD.description OR NEW.evidence_urls IS DISTINCT FROM OLD.evidence_urls
      OR NEW.employee_explanation IS DISTINCT FROM OLD.employee_explanation
      OR length(btrim(coalesce(NEW.decision_reason,'')))=0 THEN
    RAISE EXCEPTION 'Invalid cancel';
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

-- Explanation: while pending (as before), or up to 3 days after approval.
CREATE OR REPLACE FUNCTION public.brewsip_explain_violation(_record uuid, _text text, _expected_updated_at timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v public.violation_records;
BEGIN
 IF length(btrim(coalesce(_text,''))) NOT BETWEEN 1 AND 4000 THEN RAISE EXCEPTION 'Explanation required'; END IF;
 SELECT * INTO v FROM public.violation_records WHERE id=_record FOR UPDATE;
 IF NOT FOUND OR NOT private.is_own_employee(v.employee_id) OR NOT private.v1_store_active(v.store_id) THEN
  RAISE EXCEPTION 'Own pending record required';
 END IF;
 IF v.updated_at <> _expected_updated_at THEN RAISE EXCEPTION 'Biên bản vừa thay đổi, tải lại trang rồi thử lại'; END IF;
 IF v.status = 'approved' THEN
  IF v.approved_at IS NULL OR now() > v.approved_at + make_interval(days => private.v1_explain_days()) THEN
   RAISE EXCEPTION 'Đã quá % ngày kể từ khi biên bản được duyệt, không gửi giải trình được nữa', private.v1_explain_days();
  END IF;
 ELSIF v.status <> 'pending' THEN
  RAISE EXCEPTION 'Biên bản này đã bị từ chối hoặc hủy, không cần giải trình';
 END IF;
 PERFORM set_config('brewsip.violation_explain', v.id::text, true);
 UPDATE public.violation_records SET employee_explanation=btrim(_text) WHERE id=v.id;
 PERFORM set_config('brewsip.violation_explain', '', true);
END $function$;

-- "Hủy trừ điểm": approved record with an explanation -> rejected.
CREATE OR REPLACE FUNCTION public.brewsip_violation_cancel(_record uuid, _reason text, _expected_updated_at timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v public.violation_records; why text;
BEGIN
 why := nullif(btrim(coalesce(_reason,'')),'');
 IF why IS NULL THEN RAISE EXCEPTION 'Cần ghi lý do hủy trừ điểm'; END IF;
 IF length(why) > 1000 THEN RAISE EXCEPTION 'Lý do tối đa 1000 ký tự'; END IF;
 SELECT * INTO v FROM public.violation_records WHERE id=_record FOR UPDATE;
 IF NOT FOUND OR NOT private.v1_violation_visible(v.id) THEN RAISE EXCEPTION 'Không tìm thấy biên bản'; END IF;
 IF NOT private.v1_viol_can_decide(v.store_id) THEN
  RAISE EXCEPTION 'Chỉ Quản lý, Owner hoặc người được ủy quyền được hủy trừ điểm' USING ERRCODE='42501';
 END IF;
 IF NOT private.is_owner() AND (v.reported_by = auth.uid() OR private.is_own_employee(v.employee_id)) THEN
  RAISE EXCEPTION 'Không được tự hủy biên bản do mình lập hoặc của chính mình';
 END IF;
 IF v.updated_at <> _expected_updated_at THEN RAISE EXCEPTION 'Biên bản vừa thay đổi, tải lại trang rồi thử lại'; END IF;
 IF v.status <> 'approved' THEN RAISE EXCEPTION 'Chỉ hủy được biên bản đã duyệt'; END IF;
 IF v.employee_explanation IS NULL THEN RAISE EXCEPTION 'Nhân viên chưa gửi giải trình'; END IF;
 IF EXISTS (SELECT 1 FROM public.monthly_bonus_sheets bs WHERE bs.store_id=v.store_id
            AND bs.month=to_char(v.incident_date,'YYYY-MM') AND bs.status IN ('submitted','approved')) THEN
  RAISE EXCEPTION 'Bảng thưởng tháng này đã gửi hoặc đã duyệt, không hủy trừ điểm được nữa';
 END IF;
 PERFORM set_config('brewsip.violation_cancel', v.id::text, true);
 UPDATE public.violation_records SET status='rejected', decision_reason='Hủy trừ điểm: ' || why WHERE id=v.id;
 PERFORM set_config('brewsip.violation_cancel', '', true);
 -- A cancelled "Đi muộn không phép" becomes "Có phép" on the attendance record.
 UPDATE public.attendance_records SET late_status='excused',
   late_reason=left('Chấp nhận giải trình: ' || why, 500), late_by=auth.uid(), late_at=now(), updated_at=now()
 WHERE late_violation_id=v.id AND late_status='unexcused';
END $function$;

-- Banner data.
CREATE OR REPLACE FUNCTION public.brewsip_violation_notice()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 SELECT jsonb_build_object(
  'explain_days', private.v1_explain_days(),
  'mine', coalesce((SELECT jsonb_agg(jsonb_build_object('id',v.id,'name',v.rule_snapshot->>'violation_name',
       'incident_date',v.incident_date,'status',v.status,'points',v.rule_snapshot->'point_deduction',
       'until', CASE WHEN v.status='approved' THEN v.approved_at + make_interval(days => private.v1_explain_days()) END)
       ORDER BY v.created_at DESC)
     FROM public.violation_records v
     WHERE private.is_own_employee(v.employee_id) AND private.v1_store_active(v.store_id)
       AND v.employee_explanation IS NULL
       AND (v.status='pending' OR (v.status='approved' AND v.approved_at > now() - make_interval(days => private.v1_explain_days())))), '[]'::jsonb),
  'to_review', coalesce((SELECT jsonb_agg(jsonb_build_object('id',v.id,'name',v.rule_snapshot->>'violation_name',
       'incident_date',v.incident_date,'employee',e.full_name,'store_id',v.store_id) ORDER BY v.updated_at DESC)
     FROM public.violation_records v JOIN public.employees e ON e.id=v.employee_id
     WHERE v.status='approved' AND v.employee_explanation IS NOT NULL
       AND v.approved_at > now() - interval '14 days'
       AND private.v1_viol_can_decide(v.store_id)
       AND (private.is_owner() OR (v.reported_by IS DISTINCT FROM auth.uid() AND NOT private.is_own_employee(v.employee_id)))
       AND EXISTS (SELECT 1 FROM public.violation_record_events ev WHERE ev.violation_record_id=v.id
                   AND ev.event_type='explanation' AND ev.created_at > v.approved_at)), '[]'::jsonb)
 )
$function$;

REVOKE ALL ON FUNCTION private.v1_explain_days() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.v1_viol_can_decide(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.brewsip_explain_violation(uuid,text,timestamptz) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.brewsip_violation_cancel(uuid,text,timestamptz) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.brewsip_violation_notice() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_explain_violation(uuid,text,timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_violation_cancel(uuid,text,timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.brewsip_violation_notice() TO authenticated;
