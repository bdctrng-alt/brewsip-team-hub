-- V1 DRAFT 11b — PHÂN QUYỀN 6 VAI TRÒ (Owner rules 2026-12-10). Order: … → 11a → 11b. Staging first.
-- 1. Owner sees every store; everyone else only their assigned stores (unchanged).
-- 2. Everyone sees their own salary, KPI and bonus; never other people's personal data.
-- 3. Managers create content and KPI/bonus proposals; a superior approves before it applies.
-- 4. An Operating Partner (OP) works like a store Manager, and approves ONLY where the Owner
--    ticked "Ủy quyền phê duyệt" for that store (user_store_access.can_approve). Raises stay Owner-only.
-- 5. Nobody approves their own proposal; approvals are recorded (audit log + approved_by columns).
BEGIN;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_enum e JOIN pg_type t ON t.oid=e.enumtypid WHERE t.typname='app_role' AND e.enumlabel='operating_partner') THEN
    RAISE EXCEPTION 'Run 11a first';
  END IF;
  IF to_regprocedure('private.v1_can_approve(uuid)') IS NOT NULL THEN RAISE EXCEPTION '11b already applied'; END IF;
END $$;

-- ---------- Store roles may now be Operating Partner ----------
ALTER TABLE public.user_store_access DROP CONSTRAINT user_store_access_role_check;
ALTER TABLE public.user_store_access ADD CONSTRAINT user_store_access_role_check
  CHECK (role IN ('operating_partner','partner','manager','shift_leader','staff'));
ALTER TABLE public.user_store_access DROP CONSTRAINT usa_compensation_manager_only;
ALTER TABLE public.user_store_access ADD CONSTRAINT usa_compensation_manager_only
  CHECK (NOT can_view_compensation OR role IN ('manager','operating_partner'));
ALTER TABLE public.user_store_access ADD CONSTRAINT usa_approve_op_only
  CHECK (NOT can_approve OR role = 'operating_partner');

-- ---------- Role helpers ----------
-- An OP satisfies every check written for a store Manager.
CREATE OR REPLACE FUNCTION private.has_store_role(_store_id uuid, _roles public.app_role[])
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.is_owner()
     OR (private.is_active_user() AND EXISTS (
       SELECT 1 FROM public.user_store_access
       WHERE user_id = auth.uid() AND store_id = _store_id
         AND (role = ANY(_roles) OR (role = 'operating_partner' AND 'manager' = ANY(_roles)))));
$$;
-- Exact role, without the Owner or OP shortcut.
CREATE FUNCTION private.v1_role_exact(_store uuid, _roles public.app_role[]) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.is_active_user() AND EXISTS (SELECT 1 FROM public.user_store_access
    WHERE user_id=auth.uid() AND store_id=_store AND role = ANY(_roles))
$$;
-- Owner, or an OP the Owner delegated approvals to at this store.
CREATE FUNCTION private.v1_can_approve(_store uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.is_owner() OR (private.is_active_user() AND private.v1_store_active(_store) AND EXISTS (
    SELECT 1 FROM public.user_store_access WHERE user_id=auth.uid() AND store_id=_store
      AND role='operating_partner' AND can_approve))
$$;
REVOKE ALL ON FUNCTION private.v1_role_exact(uuid, public.app_role[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.v1_can_approve(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.v1_role_exact(uuid, public.app_role[]), private.v1_can_approve(uuid) TO authenticated;

-- ---------- Salary: own salary for everyone; Manager/OP only with the Owner's flag ----------
CREATE OR REPLACE FUNCTION private.can_view_compensation(_employee_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.is_owner()
     OR (private.is_active_user() AND EXISTS (
       SELECT 1 FROM public.employees e
       WHERE e.id = _employee_id AND (
         e.user_id = auth.uid()
         OR EXISTS (SELECT 1 FROM public.user_store_access usa
           WHERE usa.store_id = e.store_id AND usa.user_id = auth.uid()
             AND usa.role IN ('manager','operating_partner') AND usa.can_view_compensation))));
$$;

-- ---------- Owner assigns roles, salary flag and approval delegation ----------
CREATE FUNCTION public.brewsip_admin_set_store_access(_user uuid, _store uuid, _role public.app_role,
  _can_view_compensation boolean, _can_approve boolean, _reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  IF _user=auth.uid() THEN RAISE EXCEPTION 'Không thể tự thay đổi quyền.' USING ERRCODE='P0001'; END IF;
  IF _role='owner' THEN RAISE EXCEPTION 'Owner là vai trò toàn chuỗi.' USING ERRCODE='P0001'; END IF;
  IF _can_view_compensation AND _role NOT IN ('manager','operating_partner') THEN
    RAISE EXCEPTION 'Chỉ Quản lý hoặc Operating Partner được cấp quyền xem lương.' USING ERRCODE='P0001';
  END IF;
  IF _can_approve AND _role IS DISTINCT FROM 'operating_partner' THEN
    RAISE EXCEPTION 'Chỉ Operating Partner được ủy quyền phê duyệt.' USING ERRCODE='P0001';
  END IF;
  IF _role IS NULL THEN
    DELETE FROM public.user_store_access WHERE user_id=_user AND store_id=_store;
  ELSE
    INSERT INTO public.user_store_access(user_id, store_id, role, can_view_compensation, can_approve)
    VALUES (_user,_store,_role,coalesce(_can_view_compensation,false),coalesce(_can_approve,false))
    ON CONFLICT (user_id, store_id) DO UPDATE SET role=EXCLUDED.role,
      can_view_compensation=EXCLUDED.can_view_compensation, can_approve=EXCLUDED.can_approve;
  END IF;
  PERFORM private.v1_admin_audit('store_role_changed','user_store_access',_user,
    jsonb_build_object('store',_store,'role',_role,'can_view_compensation',_can_view_compensation,'can_approve',_can_approve),_reason);
END $$;
REVOKE ALL ON FUNCTION public.brewsip_admin_set_store_access(uuid,uuid,public.app_role,boolean,boolean,text) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_admin_set_store_access(uuid,uuid,public.app_role,boolean,boolean,text) TO authenticated;
-- The old 5-argument version keeps working and never touches can_approve.
CREATE OR REPLACE FUNCTION public.brewsip_admin_set_store_role(_user uuid, _store uuid, _role public.app_role, _can_view_compensation boolean, _reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM public.brewsip_admin_set_store_access(_user, _store, _role, _can_view_compensation,
    coalesce((SELECT can_approve FROM public.user_store_access WHERE user_id=_user AND store_id=_store), false)
      AND _role='operating_partner', _reason);
END $$;

-- Account list shows the delegation tick.
DO $$ DECLARE d text; BEGIN
  d := pg_get_functiondef('public.brewsip_admin_accounts(text)'::regprocedure);
  IF position($q$'can_view_compensation',a.can_view_compensation)$q$ IN d) = 0 THEN RAISE EXCEPTION 'brewsip_admin_accounts changed; review 11b'; END IF;
  d := replace(d, $q$'can_view_compensation',a.can_view_compensation)$q$, $q$'can_view_compensation',a.can_view_compensation,'can_approve',a.can_approve)$q$);
  EXECUTE d;
END $$;

-- ---------- Training: Manager submits ("review"), Owner / delegated OP publishes ----------
ALTER TABLE public.training_materials DROP CONSTRAINT training_materials_status_check;
ALTER TABLE public.training_materials ADD CONSTRAINT training_materials_status_check
  CHECK (status IN ('draft','review','published','archived'));
ALTER TABLE public.training_materials
  ADD COLUMN submitted_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN approved_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN approved_at timestamptz;

CREATE FUNCTION private.v1_training_review() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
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
END $$;
REVOKE ALL ON FUNCTION private.v1_training_review() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER trg_ab_training_review BEFORE INSERT OR UPDATE ON public.training_materials
  FOR EACH ROW EXECUTE FUNCTION private.v1_training_review();

-- Approval bookkeeping must not create a new content revision.
DO $$ DECLARE d text; BEGIN
  d := pg_get_functiondef('private.v1_guard_content()'::regprocedure);
  IF position($q$(to_jsonb(NEW)-'status'-'sort_order'-'updated_at'-'revision')$q$ IN d) = 0 THEN RAISE EXCEPTION 'v1_guard_content changed; review 11b'; END IF;
  d := replace(d, $q$(to_jsonb(NEW)-'status'-'sort_order'-'updated_at'-'revision')$q$, $q$(to_jsonb(NEW)-'status'-'sort_order'-'updated_at'-'revision'-'submitted_by'-'approved_by'-'approved_at')$q$);
  d := replace(d, $q$(to_jsonb(OLD)-'status'-'sort_order'-'updated_at'-'revision')$q$, $q$(to_jsonb(OLD)-'status'-'sort_order'-'updated_at'-'revision'-'submitted_by'-'approved_by'-'approved_at')$q$);
  EXECUTE d;
END $$;

-- Partner: read-only view of the store's training library.
CREATE POLICY tm_read_partner ON public.training_materials FOR SELECT TO authenticated
  USING (private.v1_store_readable(store_id) AND private.v1_role_exact(store_id, ARRAY['partner']::public.app_role[]));

-- ---------- Violations: Manager, delegated OP or Owner approve; never your own report ----------
DO $$ DECLARE d text; BEGIN
  d := pg_get_functiondef('private.v1_guard_violation()'::regprocedure);
  IF position($q$IF NOT private.has_store_role(OLD.store_id,ARRAY['manager']::public.app_role[]) OR NEW.status::text NOT IN$q$ IN d) = 0 THEN RAISE EXCEPTION 'v1_guard_violation changed; review 11b'; END IF;
  d := replace(d, $q$IF NOT private.has_store_role(OLD.store_id,ARRAY['manager']::public.app_role[]) OR NEW.status::text NOT IN$q$,
    $q$IF NOT (private.is_owner() OR private.v1_role_exact(OLD.store_id,ARRAY['manager']::public.app_role[]) OR private.v1_can_approve(OLD.store_id)) THEN RAISE EXCEPTION 'Cần Quản lý, Owner hoặc người được ủy quyền để duyệt biên bản'; END IF;
   IF OLD.reported_by = auth.uid() THEN RAISE EXCEPTION 'Không được tự duyệt biên bản do chính mình lập'; END IF;
   IF NEW.status::text NOT IN$q$);
  EXECUTE d;
END $$;

-- ---------- Raises: Manager, OP or Partner propose; only the Owner approves, never their own ----------
CREATE OR REPLACE FUNCTION private.v1_raise_can_propose(_store uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.v1_store_active(_store) AND private.has_store_role(_store, ARRAY['manager','partner']::public.app_role[])
$$;
DO $$ DECLARE d text; BEGIN
  d := pg_get_functiondef('public.brewsip_decide_raise(uuid,boolean,text,date)'::regprocedure);
  IF position($q$IF NOT FOUND OR p.status<>'pending' THEN RAISE EXCEPTION 'Đề xuất không còn chờ duyệt'; END IF;$q$ IN d) = 0 THEN RAISE EXCEPTION 'brewsip_decide_raise changed; review 11b'; END IF;
  d := replace(d, $q$IF NOT FOUND OR p.status<>'pending' THEN RAISE EXCEPTION 'Đề xuất không còn chờ duyệt'; END IF;$q$,
    $q$IF NOT FOUND OR p.status<>'pending' THEN RAISE EXCEPTION 'Đề xuất không còn chờ duyệt'; END IF;
  IF p.proposed_by = auth.uid() THEN RAISE EXCEPTION 'Không được tự duyệt đề xuất của chính mình'; END IF;$q$);
  EXECUTE d;
END $$;

-- ---------- KPI & bonus ----------
-- Propose targets: Partner, Manager, OP. Revenue + split: Manager, OP. Approve: Owner or delegated OP,
-- never the proposer. The Owner's own target or split is a direct setting and applies at once.
CREATE OR REPLACE FUNCTION public.brewsip_kpi_set_target(_store uuid, _month text, _target numeric, _tiers jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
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
END $$;

CREATE OR REPLACE FUNCTION public.brewsip_kpi_decide_target(_id uuid, _approve boolean, _note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE k public.revenue_kpis%ROWTYPE;
BEGIN
  SELECT * INTO k FROM public.revenue_kpis WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_can_approve(k.store_id) THEN RAISE EXCEPTION 'Chỉ Owner hoặc người được ủy quyền được duyệt chỉ tiêu' USING ERRCODE='42501'; END IF;
  IF k.target_status<>'pending' THEN RAISE EXCEPTION 'Chỉ tiêu không còn chờ duyệt'; END IF;
  IF k.set_by = auth.uid() THEN RAISE EXCEPTION 'Không được tự duyệt chỉ tiêu do chính mình đề xuất'; END IF;
  IF NOT _approve AND length(btrim(coalesce(_note,'')))=0 THEN RAISE EXCEPTION 'Cần lý do khi từ chối'; END IF;
  UPDATE public.revenue_kpis SET target_status=CASE WHEN _approve THEN 'approved' ELSE 'rejected' END,
    target_decided_by=auth.uid(), target_decided_at=now(), target_note=nullif(btrim(coalesce(_note,'')),''), updated_at=now()
  WHERE id=_id;
END $$;

DO $$ DECLARE f text; d text; BEGIN
  FOREACH f IN ARRAY ARRAY['public.brewsip_kpi_set_actual(uuid,numeric)','public.brewsip_kpi_save_split(uuid,jsonb,boolean)'] LOOP
    d := pg_get_functiondef(f::regprocedure);
    IF position($q$ARRAY['partner','manager']::public.app_role[]$q$ IN d) = 0 THEN RAISE EXCEPTION '% changed; review 11b', f; END IF;
    d := replace(d, $q$ARRAY['partner','manager']::public.app_role[]$q$, $q$ARRAY['manager']::public.app_role[]$q$);
    d := replace(d, 'Chỉ Quản lý, Partner hoặc Owner được chia thưởng', 'Chỉ Quản lý, Operating Partner hoặc Owner được chia thưởng');
    EXECUTE d;
  END LOOP;
END $$;
-- Owner's own split applies at once (no one above the Owner to approve it).
DO $$ DECLARE d text; BEGIN
  d := pg_get_functiondef('public.brewsip_kpi_save_split(uuid,jsonb,boolean)'::regprocedure);
  d := replace(d, $q$split_status=CASE WHEN _submit THEN 'submitted' ELSE 'draft' END,
    split_by=auth.uid(), split_at=now(), split_decided_by=NULL, split_decided_at=NULL, updated_at=now()$q$,
    $q$split_status=CASE WHEN _submit AND private.is_owner() THEN 'approved' WHEN _submit THEN 'submitted' ELSE 'draft' END,
    split_by=auth.uid(), split_at=now(),
    split_decided_by=CASE WHEN _submit AND private.is_owner() THEN auth.uid() END,
    split_decided_at=CASE WHEN _submit AND private.is_owner() THEN now() END, updated_at=now()$q$);
  IF position('WHEN _submit AND private.is_owner()' IN d) = 0 THEN RAISE EXCEPTION 'brewsip_kpi_save_split changed; review 11b'; END IF;
  EXECUTE d;
END $$;

CREATE OR REPLACE FUNCTION public.brewsip_kpi_decide_split(_id uuid, _approve boolean, _note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE k public.revenue_kpis%ROWTYPE;
BEGIN
  SELECT * INTO k FROM public.revenue_kpis WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_can_approve(k.store_id) THEN RAISE EXCEPTION 'Chỉ Owner hoặc người được ủy quyền được duyệt chia thưởng' USING ERRCODE='42501'; END IF;
  IF k.split_status<>'submitted' THEN RAISE EXCEPTION 'Bảng chia thưởng không còn chờ duyệt'; END IF;
  IF k.split_by = auth.uid() THEN RAISE EXCEPTION 'Không được tự duyệt bảng chia thưởng do chính mình lập'; END IF;
  IF NOT _approve AND length(btrim(coalesce(_note,'')))=0 THEN RAISE EXCEPTION 'Cần lý do khi trả lại'; END IF;
  UPDATE public.revenue_kpis SET split_status=CASE WHEN _approve THEN 'approved' ELSE 'draft' END,
    split_decided_by=auth.uid(), split_decided_at=now(), split_note=nullif(btrim(coalesce(_note,'')),''), updated_at=now()
  WHERE id=_id;
END $$;

-- Month view by audience: "full" (Owner, Partner, OP, Manager), "leader" (Trưởng ca: store target and
-- progress, no money per person), "self" (Nhân viên: only their own approved bonus and birthday bonus).
CREATE OR REPLACE FUNCTION public.brewsip_kpi_month(_month text, _store uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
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
$$;
CREATE OR REPLACE FUNCTION public.brewsip_kpi_contract() RETURNS int LANGUAGE sql IMMUTABLE SET search_path='' AS $$ SELECT 7 $$;

CREATE FUNCTION public.brewsip_roles_contract() RETURNS int LANGUAGE sql IMMUTABLE SET search_path='' AS $$ SELECT 11 $$;
REVOKE ALL ON FUNCTION public.brewsip_roles_contract() FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.brewsip_roles_contract() TO authenticated;
COMMIT;
