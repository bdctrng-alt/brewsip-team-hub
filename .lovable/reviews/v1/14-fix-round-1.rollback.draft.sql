-- INVERSE of 14-fix-round-1.draft.sql. Staging first; Production only with the Owner's OK and a fresh backup.
-- Function bodies below are the exact pre-14 definitions (dumped 2026-12-11 into
-- Brewsip-Backups/Staging-pre-14-20261211-1150/schema-functions-policies.json).
-- Salary history is NOT thrown away: it is copied into a backup schema before the table is dropped.
-- Rows in the new statuses are mapped back to the closest old status first.
BEGIN;
DO $$ BEGIN IF to_regclass('public.employee_compensation_history') IS NULL THEN RAISE EXCEPTION '14 is not applied'; END IF; END $$;
CREATE SCHEMA IF NOT EXISTS backup_rollback_14;
REVOKE ALL ON SCHEMA backup_rollback_14 FROM PUBLIC, anon, authenticated;
CREATE TABLE backup_rollback_14.employee_compensation_history AS TABLE public.employee_compensation_history;
CREATE TABLE backup_rollback_14.raise_proposals AS TABLE public.raise_proposals;
CREATE TABLE backup_rollback_14.revenue_kpis AS TABLE public.revenue_kpis;
CREATE TABLE backup_rollback_14.training_materials AS TABLE public.training_materials;

-- New functions
DROP FUNCTION public.brewsip_set_compensation(uuid,numeric,numeric,date,text);
DROP FUNCTION public.brewsip_compensation(uuid);
DROP FUNCTION public.brewsip_resubmit_raise(uuid,numeric,numeric,text);
DROP FUNCTION public.brewsip_my_bonus_history();
DROP FUNCTION public.brewsip_training_decide(uuid,text,text);
DROP FUNCTION public.brewsip_reportable_employees(uuid);
-- Signature changes: drop new, recreate old (below)
DROP FUNCTION public.brewsip_decide_raise(uuid,text,text,date);
DROP FUNCTION public.brewsip_raise_proposals(uuid,text,integer);
DROP FUNCTION public.brewsip_kpi_set_target(uuid,text,numeric,jsonb,boolean);
DROP FUNCTION public.brewsip_kpi_decide_target(uuid,text,text);
DROP FUNCTION public.brewsip_kpi_decide_split(uuid,text,text);

-- Salary
DROP TRIGGER trg_comp_history ON public.employee_compensation;
DROP TABLE public.employee_compensation_history;
DROP FUNCTION private.v1_comp_history();
DROP FUNCTION private.v1_comp_history_guard();
DROP POLICY comp_insert ON public.employee_compensation;
DROP POLICY comp_update ON public.employee_compensation;
CREATE POLICY comp_insert ON public.employee_compensation FOR INSERT TO authenticated WITH CHECK (private.is_owner());
CREATE POLICY comp_update ON public.employee_compensation FOR UPDATE TO authenticated USING (private.is_owner()) WITH CHECK (private.is_owner());

-- Status data back to the old sets (the trigger guards would refuse these updates, so disable them briefly)
ALTER TABLE public.raise_proposals DISABLE TRIGGER trg_raise_guard;
UPDATE public.raise_proposals SET status='rejected' WHERE status='changes_requested';
ALTER TABLE public.raise_proposals ENABLE TRIGGER trg_raise_guard;
UPDATE public.revenue_kpis SET target_status='pending' WHERE target_status='draft';
UPDATE public.revenue_kpis SET target_status='rejected' WHERE target_status='changes_requested';
UPDATE public.revenue_kpis SET split_status='draft' WHERE split_status IN ('rejected','changes_requested');
ALTER TABLE public.training_materials DISABLE TRIGGER USER;
UPDATE public.training_materials SET status='draft' WHERE status IN ('rejected','changes_requested');
ALTER TABLE public.training_materials ENABLE TRIGGER USER;

ALTER TABLE public.raise_proposals DROP CONSTRAINT raise_proposals_status_check;
ALTER TABLE public.raise_proposals ADD CONSTRAINT raise_proposals_status_check CHECK (status IN ('pending','approved','rejected','cancelled'));
ALTER TABLE public.raise_proposals DROP COLUMN decided_role;
ALTER TABLE public.revenue_kpis DROP CONSTRAINT revenue_kpis_target_status_check;
ALTER TABLE public.revenue_kpis ADD CONSTRAINT revenue_kpis_target_status_check CHECK (target_status IN ('pending','approved','rejected'));
ALTER TABLE public.revenue_kpis DROP CONSTRAINT revenue_kpis_split_status_check;
ALTER TABLE public.revenue_kpis ADD CONSTRAINT revenue_kpis_split_status_check CHECK (split_status IN ('none','draft','submitted','approved'));
ALTER TABLE public.revenue_kpis DROP COLUMN target_decided_role, DROP COLUMN split_decided_role;
ALTER TABLE public.training_materials DROP CONSTRAINT training_materials_status_check;
ALTER TABLE public.training_materials ADD CONSTRAINT training_materials_status_check CHECK (status IN ('draft','review','published','archived'));

-- Restore pre-14 function bodies
CREATE OR REPLACE FUNCTION private.can_view_compensation(_employee_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT private.is_owner()
     OR (private.is_active_user() AND EXISTS (
       SELECT 1 FROM public.employees e
       WHERE e.id = _employee_id AND (
         e.user_id = auth.uid()
         OR EXISTS (SELECT 1 FROM public.user_store_access usa
           WHERE usa.store_id = e.store_id AND usa.user_id = auth.uid()
             AND usa.role IN ('manager','operating_partner') AND usa.can_view_compensation))));
$function$;
CREATE OR REPLACE FUNCTION private.v1_raise_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Lịch sử xét tăng lương không được xóa'; END IF;
  IF OLD.status <> 'pending' THEN RAISE EXCEPTION 'Đề xuất đã đóng, không sửa được'; END IF;
  IF (to_jsonb(NEW) - 'status' - 'decided_by' - 'decided_at' - 'decision_note' - 'effective_date')
     IS DISTINCT FROM (to_jsonb(OLD) - 'status' - 'decided_by' - 'decided_at' - 'decision_note' - 'effective_date') THEN
    RAISE EXCEPTION 'Nội dung đề xuất không được sửa';
  END IF;
  RETURN NEW;
END $function$;
CREATE OR REPLACE FUNCTION public.brewsip_cancel_raise(_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  UPDATE public.raise_proposals SET status='cancelled', decided_by=auth.uid(), decided_at=now()
  WHERE id=_id AND status='pending' AND (proposed_by=auth.uid() OR private.is_owner());
  IF NOT FOUND THEN RAISE EXCEPTION 'Chỉ người đề xuất hoặc Owner hủy được đề xuất đang chờ'; END IF;
END $function$;
CREATE OR REPLACE FUNCTION public.brewsip_propose_raise(_employee uuid, _base numeric, _hourly numeric, _reason text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e public.employees%ROWTYPE; c public.employee_compensation%ROWTYPE; r uuid;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  SELECT * INTO e FROM public.employees WHERE id=_employee FOR UPDATE;
  IF NOT FOUND OR e.status<>'active' OR NOT private.v1_raise_can_propose(e.store_id) THEN RAISE EXCEPTION 'Chỉ Quản lý cửa hàng hoặc Owner được đề xuất tăng lương cho nhân viên đang làm' USING ERRCODE='42501'; END IF;
  IF e.user_id=auth.uid() THEN RAISE EXCEPTION 'Không tự đề xuất tăng lương cho chính mình' USING ERRCODE='42501'; END IF;
  IF _base IS NULL AND _hourly IS NULL THEN RAISE EXCEPTION 'Nhập mức lương đề xuất'; END IF;
  IF length(btrim(coalesce(_reason,''))) NOT BETWEEN 1 AND 2000 THEN RAISE EXCEPTION 'Cần lý do đề xuất'; END IF;
  IF EXISTS (SELECT 1 FROM public.raise_proposals WHERE employee_id=_employee AND status='pending') THEN RAISE EXCEPTION 'Nhân viên này đã có đề xuất đang chờ duyệt'; END IF;
  SELECT * INTO c FROM public.employee_compensation WHERE employee_id=_employee;
  INSERT INTO public.raise_proposals(employee_id, store_id, employee_name, proposed_by, current_base_salary, current_hourly_rate, proposed_base_salary, proposed_hourly_rate, reason, facts)
  VALUES (e.id, e.store_id, e.full_name, auth.uid(), c.base_salary, c.hourly_rate, _base, _hourly, btrim(_reason), private.v1_raise_facts(e.id))
  RETURNING id INTO r;
  RETURN r;
END $function$;
CREATE OR REPLACE FUNCTION public.brewsip_raise_candidates(_store uuid DEFAULT NULL::uuid)
 RETURNS TABLE(employee_id uuid, full_name text, employee_code text, store_id uuid, employment_type text, base_salary numeric, hourly_rate numeric, pay_visible boolean, facts jsonb, pending_id uuid)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT e.id, e.full_name, e.employee_code, e.store_id, e.employment_type::text,
    CASE WHEN private.can_view_compensation(e.id) THEN c.base_salary END,
    CASE WHEN private.can_view_compensation(e.id) THEN c.hourly_rate END,
    private.can_view_compensation(e.id),
    private.v1_raise_facts(e.id),
    (SELECT r.id FROM public.raise_proposals r WHERE r.employee_id=e.id AND r.status='pending')
  FROM public.employees e LEFT JOIN public.employee_compensation c ON c.employee_id=e.id
  WHERE e.status='active' AND (_store IS NULL OR e.store_id=_store) AND private.v1_raise_can_propose(e.store_id)
    AND (e.user_id IS DISTINCT FROM auth.uid() OR private.is_owner())
  ORDER BY e.full_name, e.id LIMIT 500
$function$;
CREATE OR REPLACE FUNCTION public.brewsip_raise_contract()
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$ SELECT 5 $function$;
CREATE OR REPLACE FUNCTION public.brewsip_kpi_save_split(_id uuid, _shares jsonb, _submit boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE k public.revenue_kpis%ROWTYPE; pool numeric; total numeric;
BEGIN
  SELECT * INTO k FROM public.revenue_kpis WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_kpi_can(k.store_id, ARRAY['manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Quản lý, Operating Partner hoặc Owner được chia thưởng' USING ERRCODE='42501';
  END IF;
  IF k.target_status<>'approved' OR k.actual_revenue IS NULL THEN RAISE EXCEPTION 'Cần chỉ tiêu đã duyệt và doanh thu thực tế trước khi chia thưởng'; END IF;
  IF k.split_status IN ('submitted','approved') THEN RAISE EXCEPTION 'Bảng chia thưởng đã gửi duyệt'; END IF;
  IF jsonb_typeof(_shares) <> 'array' OR jsonb_array_length(_shares) > 200 THEN RAISE EXCEPTION 'Danh sách chia thưởng không hợp lệ'; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(_shares) x
             WHERE jsonb_typeof(x->'amount') <> 'number' OR (x->>'amount')::numeric < 0
                OR NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.id::text = x->>'employee_id' AND e.store_id=k.store_id AND e.status='active')) THEN
    RAISE EXCEPTION 'Chỉ chia cho nhân viên đang làm tại cửa hàng, số tiền từ 0';
  END IF;
  IF (SELECT count(DISTINCT x->>'employee_id') FROM jsonb_array_elements(_shares) x) <> jsonb_array_length(_shares) THEN
    RAISE EXCEPTION 'Mỗi nhân viên chỉ một dòng';
  END IF;
  pool := (private.v1_kpi_reached(k.target_revenue, k.actual_revenue, k.tiers)->>'pool')::numeric;
  SELECT coalesce(sum(round((x->>'amount')::numeric)),0) INTO total FROM jsonb_array_elements(_shares) x;
  IF total > pool THEN RAISE EXCEPTION 'Tổng chia (%) vượt quỹ thưởng (%)', total, pool; END IF;
  IF _submit AND total = 0 AND pool > 0 THEN RAISE EXCEPTION 'Chưa chia tiền cho ai'; END IF;
  DELETE FROM public.revenue_bonus_shares WHERE kpi_id=_id;
  INSERT INTO public.revenue_bonus_shares(kpi_id, employee_id, employee_name, amount, note)
  SELECT _id, e.id, e.full_name, round((x->>'amount')::numeric), nullif(left(btrim(coalesce(x->>'note','')),500),'')
  FROM jsonb_array_elements(_shares) x JOIN public.employees e ON e.id::text = x->>'employee_id';
  UPDATE public.revenue_kpis SET split_status=CASE WHEN _submit AND private.is_owner() THEN 'approved' WHEN _submit THEN 'submitted' ELSE 'draft' END,
    split_by=auth.uid(), split_at=now(),
    split_decided_by=CASE WHEN _submit AND private.is_owner() THEN auth.uid() END,
    split_decided_at=CASE WHEN _submit AND private.is_owner() THEN now() END, updated_at=now()
  WHERE id=_id;
END $function$;
CREATE OR REPLACE FUNCTION public.brewsip_kpi_month(_month text, _store uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  WITH v AS (
    SELECT s.id, s.store_name,
      CASE WHEN private.v1_kpi_can(s.id, ARRAY['partner','manager']::public.app_role[]) THEN 'full'
           WHEN private.v1_role_exact(s.id, ARRAY['shift_leader']::public.app_role[]) THEN 'leader'
           ELSE 'self' END AS view
    FROM public.stores s
    WHERE _month ~ '^\d{4}-(0[1-9]|1[0-2])$' AND (_store IS NULL OR s.id=_store)
      AND private.v1_store_active(s.id) AND private.has_store_access(s.id)
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'store_id', v.id, 'store_name', v.store_name, 'view', v.view,
    'can_set', private.v1_kpi_can(v.id, ARRAY['partner','manager']::public.app_role[]),
    'can_split', private.v1_kpi_can(v.id, ARRAY['manager']::public.app_role[]),
    'can_approve', private.v1_can_approve(v.id),
    'kpi', CASE WHEN k.id IS NULL OR v.view='self' THEN NULL
      ELSE to_jsonb(k) || jsonb_build_object('reached', private.v1_kpi_reached(k.target_revenue, k.actual_revenue, k.tiers)) END,
    'shares', coalesce((SELECT jsonb_agg(jsonb_build_object('employee_id', b.employee_id, 'employee_name', b.employee_name, 'amount', b.amount, 'deduction', b.deduction, 'note', b.note) ORDER BY b.employee_name)
      FROM public.revenue_bonus_shares b JOIN public.employees e ON e.id=b.employee_id
      WHERE b.kpi_id=k.id AND (v.view='full' OR (e.user_id=auth.uid() AND k.split_status='approved'))), '[]'::jsonb),
    'staff', coalesce((SELECT jsonb_agg(jsonb_build_object('employee_id', e.id, 'full_name', e.full_name, 'position', e.position,
        'birthday', coalesce(extract(month FROM e.date_of_birth)::int = split_part(_month,'-',2)::int, false),
        'birth_day', extract(day FROM e.date_of_birth)::int) ORDER BY e.full_name)
      FROM public.employees e WHERE e.store_id=v.id AND e.status='active' AND (v.view='full' OR e.user_id=auth.uid())), '[]'::jsonb)
  ) ORDER BY v.store_name), '[]'::jsonb)
  FROM v LEFT JOIN public.revenue_kpis k ON k.store_id=v.id AND k.month=_month
$function$;
CREATE OR REPLACE FUNCTION public.brewsip_kpi_contract()
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$ SELECT 7 $function$;
CREATE OR REPLACE FUNCTION private.v1_guard_content()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM private.assert_active_writer(TG_TABLE_NAME,TG_OP);
 IF auth.uid() IS NULL OR NOT private.has_store_role(NEW.store_id,ARRAY['manager']::public.app_role[]) OR NOT private.v1_store_active(NEW.store_id) THEN RAISE EXCEPTION 'Content management denied'; END IF;
 IF TG_OP='INSERT' THEN NEW.created_by:=auth.uid(); NEW.created_at:=now();
 ELSE
  IF NEW.id IS DISTINCT FROM OLD.id OR NEW.store_id IS DISTINCT FROM OLD.store_id OR NEW.created_by IS DISTINCT FROM OLD.created_by OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN RAISE EXCEPTION 'Content identity immutable'; END IF;
 END IF;
 IF TG_TABLE_NAME='training_materials' THEN
  IF cardinality(NEW.target_roles)=0 OR 'owner'::public.app_role=ANY(NEW.target_roles) THEN RAISE EXCEPTION 'Invalid assignment roles'; END IF;
  IF TG_OP='INSERT' THEN NEW.revision:=1;
  ELSIF (to_jsonb(NEW)-'status'-'sort_order'-'updated_at'-'revision'-'submitted_by'-'approved_by'-'approved_at') IS DISTINCT FROM (to_jsonb(OLD)-'status'-'sort_order'-'updated_at'-'revision'-'submitted_by'-'approved_by'-'approved_at') THEN NEW.revision:=OLD.revision+1;
  ELSE NEW.revision:=OLD.revision; END IF;
  IF EXISTS(SELECT 1 FROM unnest(NEW.attachment_paths) p WHERE p !~ ('^'||NEW.store_id::text||'/materials/'||NEW.id::text||'/[a-f0-9-]{36}\.(pdf|jpg|png|webp|mp4|webm)$') OR NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='brewsip-training' AND o.name=p)) THEN RAISE EXCEPTION 'Invalid material attachment'; END IF;
 ELSIF TG_TABLE_NAME='checklist_templates' THEN
  IF TG_OP='INSERT' THEN NEW.version:=1;
  ELSE
   IF EXISTS(SELECT 1 FROM public.checklist_shift_runs r CROSS JOIN LATERAL jsonb_array_elements(r.template_snapshot->'items') i WHERE r.template_id=OLD.id AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(NEW.items) n WHERE n->>'id'=i->>'id')) THEN RAISE EXCEPTION 'Cannot delete previously used item'; END IF;
   IF (to_jsonb(NEW)-'is_active'-'updated_at'-'version') IS DISTINCT FROM (to_jsonb(OLD)-'is_active'-'updated_at'-'version') THEN NEW.version:=OLD.version+1; ELSE NEW.version:=OLD.version; END IF;
  END IF;
  IF jsonb_typeof(NEW.items)<>'array' OR jsonb_array_length(NEW.items)=0 OR jsonb_array_length(NEW.items)>100 THEN RAISE EXCEPTION 'Template needs 1-100 items'; END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(NEW.items) x WHERE coalesce(btrim(x->>'label'),'')='' OR jsonb_typeof(x->'required') IS DISTINCT FROM 'boolean' OR jsonb_typeof(x->'evidence_required') IS DISTINCT FROM 'boolean'
    OR (x ? 'time' AND (jsonb_typeof(x->'time') <> 'string' OR length(x->>'time') > 20))
    OR (x ? 'weekdays' AND (jsonb_typeof(x->'weekdays') <> 'array' OR jsonb_array_length(x->'weekdays') > 7
        OR EXISTS (SELECT 1 FROM jsonb_array_elements(x->'weekdays') w WHERE w::text NOT IN ('1','2','3','4','5','6','7'))))) THEN RAISE EXCEPTION 'Invalid checklist item'; END IF;
  IF (SELECT count(*) FROM jsonb_array_elements(NEW.items))<>(SELECT count(DISTINCT x->>'id') FROM jsonb_array_elements(NEW.items) x) THEN RAISE EXCEPTION 'Duplicate item ids'; END IF;
  PERFORM (x->>'id')::uuid FROM jsonb_array_elements(NEW.items) x;
 END IF;
 RETURN NEW;
END $function$;
CREATE OR REPLACE FUNCTION private.v1_training_review()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE changed boolean;
BEGIN
  IF auth.uid() IS NULL THEN RETURN NEW; END IF;
  changed := TG_OP='INSERT' OR (to_jsonb(NEW)-'status'-'sort_order'-'updated_at'-'revision'-'submitted_by'-'approved_by'-'approved_at')
    IS DISTINCT FROM (to_jsonb(OLD)-'status'-'sort_order'-'updated_at'-'revision'-'submitted_by'-'approved_by'-'approved_at');
  IF NEW.status='published' AND (changed OR OLD.status<>'published') THEN
    IF NOT private.v1_can_approve(NEW.store_id) THEN
      RAISE EXCEPTION 'Tài liệu cần Owner hoặc người được ủy quyền duyệt. Hãy chọn "Gửi duyệt".';
    END IF;
    IF NOT private.is_owner() AND (TG_OP='INSERT' OR auth.uid() = OLD.submitted_by OR auth.uid() = OLD.created_by OR changed) THEN
      RAISE EXCEPTION 'Không được tự duyệt tài liệu do chính mình soạn.';
    END IF;
    NEW.approved_by := auth.uid(); NEW.approved_at := now();
  ELSIF NEW.status='review' AND (changed OR TG_OP='INSERT' OR OLD.status<>'review') THEN
    NEW.submitted_by := auth.uid(); NEW.approved_by := NULL; NEW.approved_at := NULL;
  ELSIF TG_OP='UPDATE' THEN
    NEW.submitted_by := OLD.submitted_by; NEW.approved_by := OLD.approved_by; NEW.approved_at := OLD.approved_at;
  ELSE
    NEW.submitted_by := NULL; NEW.approved_by := NULL; NEW.approved_at := NULL;
  END IF;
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
CREATE OR REPLACE FUNCTION private.v1_guard_history()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE m public.training_materials; t public.checklist_templates; r public.checklist_shift_runs; item jsonb; v uuid;
BEGIN
 PERFORM private.assert_active_writer(TG_TABLE_NAME,TG_OP);
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Feature write requires verified caller'; END IF;
 IF TG_OP='UPDATE' AND (NEW.id IS DISTINCT FROM OLD.id OR NEW.created_at IS DISTINCT FROM OLD.created_at OR NEW.created_by IS DISTINCT FROM OLD.created_by) THEN RAISE EXCEPTION 'Historical identity immutable'; END IF;
 IF TG_TABLE_NAME='training_completions' THEN
  IF TG_OP<>'INSERT' THEN RAISE EXCEPTION 'Completion append-only'; END IF;
  SELECT * INTO STRICT m FROM public.training_materials WHERE id=NEW.material_id AND store_id=NEW.store_id FOR SHARE;
  IF m.status<>'published' OR NEW.material_revision<>m.revision OR NEW.user_id<>auth.uid() OR NOT private.v1_store_active(m.store_id) OR NOT private.has_store_role(m.store_id,m.target_roles) THEN RAISE EXCEPTION 'Training acknowledgment denied or stale'; END IF;
  SELECT id INTO STRICT v FROM public.training_material_versions WHERE material_id=m.id AND revision=m.revision;
  NEW.material_version_id:=v; NEW.material_snapshot:=to_jsonb(m); NEW.completed_at:=now(); NEW.created_by:=auth.uid(); NEW.created_at:=now();
 ELSIF TG_TABLE_NAME='checklist_shift_runs' THEN
  IF TG_OP='INSERT' THEN
   SELECT * INTO STRICT t FROM public.checklist_templates WHERE id=NEW.template_id AND store_id=NEW.store_id FOR UPDATE;
   IF NOT t.is_active THEN RAISE EXCEPTION 'Inactive template'; END IF;
   SELECT id INTO STRICT v FROM public.checklist_template_versions WHERE template_id=t.id AND version=t.version;
   NEW.template_version_id:=v; NEW.kind:=t.kind; NEW.template_snapshot:=jsonb_set(to_jsonb(t), '{items}', coalesce((
     SELECT jsonb_agg(x ORDER BY o) FROM jsonb_array_elements(t.items) WITH ORDINALITY AS i(x, o)
     WHERE NOT (x ? 'weekdays') OR jsonb_array_length(x->'weekdays') = 0
        OR (x->'weekdays') @> to_jsonb(extract(isodow FROM NEW.run_date)::int)), '[]'::jsonb)); NEW.created_by:=auth.uid(); NEW.created_at:=now(); NEW.status:='open'; NEW.completed_at:=NULL;
  ELSE
   IF OLD.status='completed' OR (to_jsonb(NEW)-'status'-'completed_at'-'updated_at'-'busy'-'note') IS DISTINCT FROM (to_jsonb(OLD)-'status'-'completed_at'-'updated_at'-'busy'-'note') THEN RAISE EXCEPTION 'Run history immutable'; END IF;
   IF NEW.status='completed' THEN
    IF EXISTS(SELECT 1 FROM jsonb_array_elements(OLD.template_snapshot->'items') x WHERE (x->>'required')::boolean AND NOT EXISTS(SELECT 1 FROM public.checklist_item_responses q WHERE q.run_id=OLD.id AND q.item_id=(x->>'id')::uuid AND q.completed AND (NOT (x->>'evidence_required')::boolean OR cardinality(q.evidence_paths)>0))) THEN RAISE EXCEPTION 'Mandatory items incomplete'; END IF;
    NEW.completed_at:=now();
   ELSE NEW.completed_at:=NULL; END IF;
  END IF;
 ELSE
  SELECT * INTO STRICT r FROM public.checklist_shift_runs WHERE id=NEW.run_id AND store_id=NEW.store_id FOR UPDATE;
  IF r.status<>'open' THEN RAISE EXCEPTION 'Completed run immutable'; END IF;
  IF TG_OP='UPDATE' AND (NEW.run_id IS DISTINCT FROM OLD.run_id OR NEW.store_id IS DISTINCT FROM OLD.store_id OR NEW.item_id IS DISTINCT FROM OLD.item_id) THEN RAISE EXCEPTION 'Response identity immutable'; END IF;
  SELECT x INTO item FROM jsonb_array_elements(r.template_snapshot->'items') x WHERE x->>'id'=NEW.item_id::text;
  IF item IS NULL THEN RAISE EXCEPTION 'Item not in run snapshot'; END IF;
  IF NEW.completed AND (item->>'evidence_required')::boolean AND cardinality(NEW.evidence_paths)=0 THEN RAISE EXCEPTION 'Evidence required'; END IF;
  IF EXISTS(SELECT 1 FROM unnest(NEW.evidence_paths) p WHERE p !~ ('^'||r.store_id::text||'/runs/'||r.id::text||'/[a-f0-9-]{36}\.(jpg|png|webp)$') OR NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='brewsip-checklists' AND o.name=p)) THEN RAISE EXCEPTION 'Invalid evidence object'; END IF;
  IF TG_OP='INSERT' THEN NEW.created_by:=auth.uid(); NEW.created_at:=now(); END IF;
  NEW.performed_by:=auth.uid(); NEW.performed_at:=now();
 END IF;
 RETURN NEW;
END $function$;
CREATE OR REPLACE FUNCTION public.brewsip_person_names(_ids uuid[])
 RETURNS TABLE(user_id uuid, full_name text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT e.user_id, e.full_name FROM public.employees e
  WHERE private.is_active_user() AND e.user_id = ANY(_ids[1:200])
    AND (e.user_id=auth.uid() OR private.has_store_access(e.store_id))
$function$;
-- Recreate pre-14 signatures
CREATE OR REPLACE FUNCTION public.brewsip_decide_raise(_id uuid, _approve boolean, _note text, _effective date)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE p public.raise_proposals%ROWTYPE;
BEGIN
  PERFORM private.v1_require_owner();
  SELECT * INTO p FROM public.raise_proposals WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR p.status<>'pending' THEN RAISE EXCEPTION 'Đề xuất không còn chờ duyệt'; END IF;
  IF p.proposed_by = auth.uid() AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt đề xuất của chính mình'; END IF;
  IF NOT _approve AND length(btrim(coalesce(_note,'')))=0 THEN RAISE EXCEPTION 'Cần lý do khi từ chối'; END IF;
  IF _approve THEN
    PERFORM 1 FROM public.employees WHERE id=p.employee_id AND status='active' FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Nhân viên không còn làm việc'; END IF;
    INSERT INTO public.employee_compensation(employee_id, base_salary, hourly_rate)
    VALUES (p.employee_id, p.proposed_base_salary, p.proposed_hourly_rate)
    ON CONFLICT (employee_id) DO UPDATE SET
      base_salary=coalesce(EXCLUDED.base_salary, public.employee_compensation.base_salary),
      hourly_rate=coalesce(EXCLUDED.hourly_rate, public.employee_compensation.hourly_rate);
  END IF;
  UPDATE public.raise_proposals SET status=CASE WHEN _approve THEN 'approved' ELSE 'rejected' END,
    decided_by=auth.uid(), decided_at=now(), decision_note=nullif(btrim(coalesce(_note,'')),''),
    effective_date=CASE WHEN _approve THEN coalesce(_effective, current_date) END
  WHERE id=_id;
END $function$;
CREATE OR REPLACE FUNCTION public.brewsip_raise_proposals(_store uuid DEFAULT NULL::uuid, _status text DEFAULT NULL::text, _page integer DEFAULT 1)
 RETURNS TABLE(id uuid, employee_id uuid, employee_name text, store_id uuid, proposed_by uuid, current_base_salary numeric, current_hourly_rate numeric, proposed_base_salary numeric, proposed_hourly_rate numeric, reason text, facts jsonb, status text, decided_by uuid, decided_at timestamp with time zone, decision_note text, effective_date date, created_at timestamp with time zone, total bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT r.id, r.employee_id, r.employee_name, r.store_id, r.proposed_by,
    CASE WHEN private.can_view_compensation(r.employee_id) THEN r.current_base_salary END,
    CASE WHEN private.can_view_compensation(r.employee_id) THEN r.current_hourly_rate END,
    r.proposed_base_salary, r.proposed_hourly_rate, r.reason, r.facts, r.status, r.decided_by, r.decided_at, r.decision_note, r.effective_date, r.created_at,
    count(*) OVER ()
  FROM public.raise_proposals r
  WHERE private.is_active_user() AND (private.is_owner() OR private.v1_raise_can_propose(r.store_id))
    AND (_store IS NULL OR r.store_id=_store) AND (_status IS NULL OR r.status=_status)
    AND (r.employee_id NOT IN (SELECT e.id FROM public.employees e WHERE e.user_id=auth.uid()) OR private.is_owner())
  ORDER BY (r.status='pending') DESC, r.created_at DESC, r.id
  OFFSET (greatest(least(_page,10000),1)-1)*20 LIMIT 20
$function$;
CREATE OR REPLACE FUNCTION public.brewsip_kpi_set_target(_store uuid, _month text, _target numeric, _tiers jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE k public.revenue_kpis%ROWTYPE; clean jsonb; own boolean := private.is_owner(); r uuid;
BEGIN
  IF NOT private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Owner, Partner, Operating Partner hoặc Quản lý được đặt chỉ tiêu' USING ERRCODE='42501';
  END IF;
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  IF _target IS NULL OR _target < 1 THEN RAISE EXCEPTION 'Nhập chỉ tiêu doanh thu'; END IF;
  clean := private.v1_kpi_clean_tiers(_tiers);
  SELECT * INTO k FROM public.revenue_kpis WHERE store_id=_store AND month=_month FOR UPDATE;
  IF FOUND THEN
    IF k.split_status IN ('submitted','approved') THEN RAISE EXCEPTION 'Đã chia thưởng tháng này, không sửa chỉ tiêu được'; END IF;
    IF k.target_status='approved' AND NOT own THEN RAISE EXCEPTION 'Chỉ tiêu đã được duyệt; chỉ Owner sửa được'; END IF;
    UPDATE public.revenue_kpis SET target_revenue=round(_target), tiers=clean,
      target_status=CASE WHEN own THEN 'approved' ELSE 'pending' END, set_by=auth.uid(), set_at=now(),
      target_decided_by=CASE WHEN own THEN auth.uid() END, target_decided_at=CASE WHEN own THEN now() END,
      target_note=NULL, updated_at=now()
    WHERE id=k.id RETURNING id INTO r;
  ELSE
    INSERT INTO public.revenue_kpis(store_id, month, target_revenue, tiers, target_status, set_by, target_decided_by, target_decided_at)
    VALUES (_store, _month, round(_target), clean, CASE WHEN own THEN 'approved' ELSE 'pending' END, auth.uid(),
      CASE WHEN own THEN auth.uid() END, CASE WHEN own THEN now() END)
    RETURNING id INTO r;
  END IF;
  RETURN r;
END $function$;
CREATE OR REPLACE FUNCTION public.brewsip_kpi_decide_target(_id uuid, _approve boolean, _note text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE k public.revenue_kpis%ROWTYPE;
BEGIN
  SELECT * INTO k FROM public.revenue_kpis WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_can_approve(k.store_id) THEN RAISE EXCEPTION 'Chỉ Owner hoặc người được ủy quyền được duyệt chỉ tiêu' USING ERRCODE='42501'; END IF;
  IF k.target_status<>'pending' THEN RAISE EXCEPTION 'Chỉ tiêu không còn chờ duyệt'; END IF;
  IF k.set_by = auth.uid() AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt chỉ tiêu do chính mình đề xuất'; END IF;
  IF NOT _approve AND length(btrim(coalesce(_note,'')))=0 THEN RAISE EXCEPTION 'Cần lý do khi từ chối'; END IF;
  UPDATE public.revenue_kpis SET target_status=CASE WHEN _approve THEN 'approved' ELSE 'rejected' END,
    target_decided_by=auth.uid(), target_decided_at=now(), target_note=nullif(btrim(coalesce(_note,'')),''), updated_at=now()
  WHERE id=_id;
END $function$;
CREATE OR REPLACE FUNCTION public.brewsip_kpi_decide_split(_id uuid, _approve boolean, _note text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE k public.revenue_kpis%ROWTYPE;
BEGIN
  SELECT * INTO k FROM public.revenue_kpis WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_can_approve(k.store_id) THEN RAISE EXCEPTION 'Chỉ Owner hoặc người được ủy quyền được duyệt chia thưởng' USING ERRCODE='42501'; END IF;
  IF k.split_status<>'submitted' THEN RAISE EXCEPTION 'Bảng chia thưởng không còn chờ duyệt'; END IF;
  IF k.split_by = auth.uid() AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt bảng chia thưởng do chính mình lập'; END IF;
  IF NOT _approve AND length(btrim(coalesce(_note,'')))=0 THEN RAISE EXCEPTION 'Cần lý do khi trả lại'; END IF;
  UPDATE public.revenue_kpis SET split_status=CASE WHEN _approve THEN 'approved' ELSE 'draft' END,
    split_decided_by=auth.uid(), split_decided_at=now(), split_note=nullif(btrim(coalesce(_note,'')),''), updated_at=now()
  WHERE id=_id;
END $function$;

-- Drop columns only after v1_guard_content/v1_training_review no longer reference them
ALTER TABLE public.training_materials DROP COLUMN review_note, DROP COLUMN reviewed_by, DROP COLUMN reviewed_at;
GRANT EXECUTE ON FUNCTION public.brewsip_decide_raise(uuid,boolean,text,date), public.brewsip_raise_proposals(uuid,text,integer),
  public.brewsip_kpi_set_target(uuid,text,numeric,jsonb), public.brewsip_kpi_decide_target(uuid,boolean,text),
  public.brewsip_kpi_decide_split(uuid,boolean,text) TO authenticated;
REVOKE ALL ON FUNCTION public.brewsip_decide_raise(uuid,boolean,text,date), public.brewsip_raise_proposals(uuid,text,integer),
  public.brewsip_kpi_set_target(uuid,text,numeric,jsonb), public.brewsip_kpi_decide_target(uuid,boolean,text),
  public.brewsip_kpi_decide_split(uuid,boolean,text) FROM PUBLIC, anon;
DROP FUNCTION private.v1_can_decide_raise(uuid,uuid);
DROP FUNCTION private.can_edit_compensation(uuid);
DROP FUNCTION private.v1_person_label(uuid);
DROP FUNCTION private.v1_my_rank(uuid);
DROP FUNCTION private.v1_employee_rank(uuid);
DROP FUNCTION private.v1_user_role_at(uuid,uuid);
DROP FUNCTION private.v1_role_rank(text);
COMMIT;
-- The app build from the fix-round-1 branch needs 14 (raise contract 6, KPI contract 8); after rollback,
-- deploy the previous app build (main before the fix-round-1 PR).
