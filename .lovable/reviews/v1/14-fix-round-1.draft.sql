-- V1 DRAFT 14 — FIX ROUND 1 after the 6-role test (Owner spec 2026-12-11). Order: … → 13 → 14.
-- Staging first. NEVER run on Production before the Owner accepts the Staging retest.
-- Backup before running: schema backup_pre_14_<date> (row copies of affected tables) + JSON dump of
-- functions/policies/constraints. Inverse: 14-fix-round-1.rollback.draft.sql.
--
-- A. Role rank (Owner > Operating Partner > Partner > Quản lý > Trưởng ca > Nhân viên) helpers.
-- B. Salary (L1, N1): Owner everywhere; Operating Partner and Partner see salaries in their stores;
--    a Manager only with the "Xem lương" tick; everyone sees their own. Owner and Partner (assigned
--    store, lower-ranked staff, never themselves) enter/edit salary. Every change is written to
--    append-only employee_compensation_history (who, role, effective date, source, note).
-- C. Raises (L1, L3, L4, N2): Owner or Partner of the store approves (no self-approval except the
--    Owner); new statuses "Yêu cầu chỉnh sửa" (reason required) with resubmit by the proposer; the
--    list returns proposer/approver names and the approver's role; proposed pay is masked for people
--    who may not see salaries (except their own proposal).
-- D. KPI (L4, N2, N5, R4): target "Bản nháp" / "Yêu cầu chỉnh sửa"; split "Từ chối" / "Yêu cầu
--    chỉnh sửa"; approver role recorded (owner / operating_partner); store bonus pool never goes to
--    Quản lý, Operating Partner, Partner or Owner; staff see the approved target, tiers and reached
--    tier of their store (not the revenue figure), plus their own bonus history.
-- E. Training (N2): "Từ chối" / "Yêu cầu chỉnh sửa" with a required reason, by the Owner or a
--    delegated Operating Partner, never the author; author edits and sends again.
-- F. Violations: a lower rank cannot file a report against a higher rank.
-- G. Checklist (N4): only Trưởng ca, Quản lý, Operating Partner or Owner close a shift run.
-- H. Names: the Owner's name label resolves for everyone in the store ("Chủ thương hiệu").
BEGIN;
DO $$ BEGIN
  IF to_regprocedure('public.brewsip_checklist_contract()') IS NULL THEN RAISE EXCEPTION 'Run 13 first'; END IF;
  IF to_regclass('public.employee_compensation_history') IS NOT NULL THEN RAISE EXCEPTION '14 already applied'; END IF;
END $$;

-- ───────────────────────── A. Rank helpers ─────────────────────────
CREATE FUNCTION private.v1_role_rank(_r text) RETURNS int LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$
  SELECT CASE _r WHEN 'owner' THEN 60 WHEN 'operating_partner' THEN 50 WHEN 'partner' THEN 40
    WHEN 'manager' THEN 30 WHEN 'shift_leader' THEN 20 WHEN 'staff' THEN 10 ELSE 0 END $$;

-- Highest role a user holds at a store ('owner' for an Owner), NULL when none.
CREATE FUNCTION private.v1_user_role_at(_user uuid, _store uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT CASE WHEN _user IS NULL THEN NULL
    WHEN EXISTS (SELECT 1 FROM public.user_roles WHERE user_id=_user AND role='owner') THEN 'owner'
    ELSE (SELECT a.role::text FROM public.user_store_access a WHERE a.user_id=_user AND a.store_id=_store
          ORDER BY private.v1_role_rank(a.role::text) DESC LIMIT 1) END $$;

-- Rank of an employee record: the role its linked account holds at the employee's store; an
-- employee without an account (or without a store role) ranks as Nhân viên.
CREATE FUNCTION private.v1_employee_rank(_employee uuid) RETURNS int
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT greatest(10, private.v1_role_rank(private.v1_user_role_at(e.user_id, e.store_id)))
  FROM public.employees e WHERE e.id=_employee $$;

-- Rank of the caller at a store (0 = no role there).
CREATE FUNCTION private.v1_my_rank(_store uuid) RETURNS int
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT CASE WHEN private.is_owner() THEN 60 WHEN NOT private.is_active_user() THEN 0
    ELSE private.v1_role_rank(private.v1_user_role_at(auth.uid(), _store)) END $$;

-- Display label of an account: the linked employee's name, else "Chủ thương hiệu" for an Owner.
CREATE FUNCTION private.v1_person_label(_user uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT CASE WHEN _user IS NULL THEN NULL ELSE coalesce(
    (SELECT e.full_name FROM public.employees e WHERE e.user_id=_user ORDER BY e.created_at LIMIT 1),
    CASE WHEN EXISTS (SELECT 1 FROM public.user_roles WHERE user_id=_user AND role='owner') THEN 'Chủ thương hiệu' END,
    'Tài khoản không còn hồ sơ') END $$;

REVOKE ALL ON FUNCTION private.v1_role_rank(text), private.v1_user_role_at(uuid,uuid), private.v1_employee_rank(uuid),
  private.v1_my_rank(uuid), private.v1_person_label(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.v1_role_rank(text), private.v1_user_role_at(uuid,uuid), private.v1_employee_rank(uuid),
  private.v1_my_rank(uuid), private.v1_person_label(uuid) TO authenticated;

-- ───────────────────────── B. Salary ─────────────────────────
CREATE OR REPLACE FUNCTION private.can_view_compensation(_employee_id uuid)
 RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT private.is_owner()
     OR (private.is_active_user() AND EXISTS (
       SELECT 1 FROM public.employees e
       WHERE e.id = _employee_id AND (
         e.user_id = auth.uid()
         OR EXISTS (SELECT 1 FROM public.user_store_access usa
           WHERE usa.store_id = e.store_id AND usa.user_id = auth.uid()
             AND (usa.role IN ('operating_partner','partner')
                  OR (usa.role = 'manager' AND usa.can_view_compensation))))));
$function$;

-- Owner anywhere; Partner only in an active assigned store, only for lower-ranked staff, never self.
CREATE FUNCTION private.can_edit_compensation(_employee_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT private.is_owner()
    OR (private.is_active_user() AND EXISTS (
      SELECT 1 FROM public.employees e
      WHERE e.id=_employee_id AND e.user_id IS DISTINCT FROM auth.uid()
        AND private.v1_store_active(e.store_id)
        AND private.v1_role_exact(e.store_id, ARRAY['partner']::public.app_role[])
        AND private.v1_employee_rank(e.id) < 40)) $$;
REVOKE ALL ON FUNCTION private.can_edit_compensation(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.can_edit_compensation(uuid) TO authenticated;

DROP POLICY comp_insert ON public.employee_compensation;
DROP POLICY comp_update ON public.employee_compensation;
CREATE POLICY comp_insert ON public.employee_compensation FOR INSERT TO authenticated
  WITH CHECK (private.can_edit_compensation(employee_id));
CREATE POLICY comp_update ON public.employee_compensation FOR UPDATE TO authenticated
  USING (private.can_edit_compensation(employee_id)) WITH CHECK (private.can_edit_compensation(employee_id));

CREATE TABLE public.employee_compensation_history (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  employee_id uuid NOT NULL REFERENCES public.employees(id),
  store_id uuid NOT NULL REFERENCES public.stores(id),
  old_base_salary numeric, old_hourly_rate numeric,
  base_salary numeric, hourly_rate numeric,
  effective_date date NOT NULL DEFAULT current_date,
  source text NOT NULL CHECK (source IN ('initial','manual','raise','legacy')),
  raise_id uuid REFERENCES public.raise_proposals(id),
  note text CHECK (note IS NULL OR length(note) <= 2000),
  changed_by uuid,
  changed_by_role text,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX employee_compensation_history_emp ON public.employee_compensation_history(employee_id, created_at DESC);
ALTER TABLE public.employee_compensation_history ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.employee_compensation_history FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.employee_compensation_history TO authenticated;
CREATE POLICY ch_select ON public.employee_compensation_history FOR SELECT TO authenticated
  USING (private.can_view_compensation(employee_id));

CREATE FUNCTION private.v1_comp_history_guard() RETURNS trigger LANGUAGE plpgsql SET search_path TO '' AS $$
BEGIN RAISE EXCEPTION 'Lịch sử lương không được sửa hoặc xóa'; END $$;
CREATE TRIGGER trg_comp_history_guard BEFORE UPDATE OR DELETE ON public.employee_compensation_history
  FOR EACH ROW EXECUTE FUNCTION private.v1_comp_history_guard();

-- Every salary write (form, raise approval, direct table write) leaves one history row.
-- Callers may describe the change with transaction-local settings brewsip.comp_source /
-- comp_effective / comp_note / comp_raise.
CREATE FUNCTION private.v1_comp_history() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE src text := nullif(current_setting('brewsip.comp_source', true), '');
BEGIN
  IF TG_OP='UPDATE' AND NEW.base_salary IS NOT DISTINCT FROM OLD.base_salary
     AND NEW.hourly_rate IS NOT DISTINCT FROM OLD.hourly_rate THEN RETURN NEW; END IF;
  INSERT INTO public.employee_compensation_history(employee_id, store_id, old_base_salary, old_hourly_rate,
    base_salary, hourly_rate, effective_date, source, raise_id, note, changed_by, changed_by_role)
  SELECT NEW.employee_id, e.store_id,
    CASE WHEN TG_OP='UPDATE' THEN OLD.base_salary END, CASE WHEN TG_OP='UPDATE' THEN OLD.hourly_rate END,
    NEW.base_salary, NEW.hourly_rate,
    coalesce(nullif(current_setting('brewsip.comp_effective', true), '')::date, current_date),
    coalesce(src, CASE WHEN TG_OP='INSERT' THEN 'initial' ELSE 'manual' END),
    nullif(current_setting('brewsip.comp_raise', true), '')::uuid,
    nullif(current_setting('brewsip.comp_note', true), ''),
    auth.uid(), private.v1_user_role_at(auth.uid(), e.store_id)
  FROM public.employees e WHERE e.id=NEW.employee_id;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_comp_history AFTER INSERT OR UPDATE ON public.employee_compensation
  FOR EACH ROW EXECUTE FUNCTION private.v1_comp_history();

-- Salaries that existed before 14 get one "legacy" row so the history starts from today's value.
INSERT INTO public.employee_compensation_history(employee_id, store_id, base_salary, hourly_rate, effective_date, source, note, created_at)
SELECT c.employee_id, e.store_id, c.base_salary, c.hourly_rate, c.updated_at::date, 'legacy',
  'Mức lương có trước khi bật lịch sử lương', c.updated_at
FROM public.employee_compensation c JOIN public.employees e ON e.id=c.employee_id;

CREATE FUNCTION public.brewsip_set_compensation(_employee uuid, _base numeric, _hourly numeric, _effective date, _note text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE e public.employees%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  SELECT * INTO e FROM public.employees WHERE id=_employee FOR UPDATE;
  IF NOT FOUND OR NOT private.can_edit_compensation(_employee) THEN
    RAISE EXCEPTION 'Chỉ Owner hoặc Partner của cửa hàng được nhập/sửa lương (không sửa lương của chính mình hoặc cấp trên)' USING ERRCODE='42501';
  END IF;
  IF e.status='resigned' THEN RAISE EXCEPTION 'Nhân viên đã nghỉ việc'; END IF;
  IF _base IS NULL AND _hourly IS NULL THEN RAISE EXCEPTION 'Nhập lương theo giờ hoặc lương tháng'; END IF;
  IF coalesce(_base,0) < 0 OR coalesce(_base,0) > 1000000000 OR coalesce(_hourly,0) < 0 OR coalesce(_hourly,0) > 10000000 THEN
    RAISE EXCEPTION 'Mức lương không hợp lệ'; END IF;
  IF _effective IS NOT NULL AND _effective > current_date + 366 THEN RAISE EXCEPTION 'Ngày áp dụng quá xa'; END IF;
  PERFORM set_config('brewsip.comp_source', CASE WHEN EXISTS (SELECT 1 FROM public.employee_compensation WHERE employee_id=_employee) THEN 'manual' ELSE 'initial' END, true);
  PERFORM set_config('brewsip.comp_effective', coalesce(_effective, current_date)::text, true);
  PERFORM set_config('brewsip.comp_note', left(btrim(coalesce(_note,'')), 2000), true);
  PERFORM set_config('brewsip.comp_raise', '', true);
  INSERT INTO public.employee_compensation(employee_id, base_salary, hourly_rate)
  VALUES (_employee, round(_base), round(_hourly))
  ON CONFLICT (employee_id) DO UPDATE SET base_salary=EXCLUDED.base_salary, hourly_rate=EXCLUDED.hourly_rate;
  PERFORM set_config('brewsip.comp_source', '', true);
  PERFORM set_config('brewsip.comp_effective', '', true);
  PERFORM set_config('brewsip.comp_note', '', true);
END $$;

-- Current pay + history of one employee, only for people allowed to see it.
CREATE FUNCTION public.brewsip_compensation(_employee uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT CASE WHEN NOT private.can_view_compensation(_employee) THEN NULL ELSE jsonb_build_object(
    'can_edit', private.can_edit_compensation(_employee),
    'current', (SELECT jsonb_build_object('base_salary', c.base_salary, 'hourly_rate', c.hourly_rate, 'updated_at', c.updated_at)
                FROM public.employee_compensation c WHERE c.employee_id=_employee),
    'history', coalesce((SELECT jsonb_agg(jsonb_build_object('id', h.id, 'old_base_salary', h.old_base_salary,
        'old_hourly_rate', h.old_hourly_rate, 'base_salary', h.base_salary, 'hourly_rate', h.hourly_rate,
        'effective_date', h.effective_date, 'source', h.source, 'note', h.note, 'created_at', h.created_at,
        'changed_by_name', private.v1_person_label(h.changed_by), 'changed_by_role', h.changed_by_role)
        ORDER BY h.created_at DESC, h.id)
      FROM (SELECT * FROM public.employee_compensation_history WHERE employee_id=_employee ORDER BY created_at DESC LIMIT 50) h), '[]'::jsonb)) END $$;

-- ───────────────────────── C. Raises ─────────────────────────
ALTER TABLE public.raise_proposals ADD COLUMN decided_role text;
ALTER TABLE public.raise_proposals DROP CONSTRAINT raise_proposals_status_check;
ALTER TABLE public.raise_proposals ADD CONSTRAINT raise_proposals_status_check
  CHECK (status IN ('pending','approved','rejected','cancelled','changes_requested'));

CREATE OR REPLACE FUNCTION private.v1_raise_guard() RETURNS trigger LANGUAGE plpgsql SET search_path TO '' AS $function$
DECLARE dec text[] := ARRAY['status','decided_by','decided_at','decision_note','effective_date','decided_role'];
        body text[] := ARRAY['proposed_base_salary','proposed_hourly_rate','reason','facts','current_base_salary','current_hourly_rate'];
BEGIN
  IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Lịch sử xét tăng lương không được xóa'; END IF;
  IF OLD.status NOT IN ('pending','changes_requested') THEN RAISE EXCEPTION 'Đề xuất đã đóng, không sửa được'; END IF;
  IF OLD.status='changes_requested' AND NEW.status='pending' THEN
    IF (to_jsonb(NEW) - dec - body) IS DISTINCT FROM (to_jsonb(OLD) - dec - body) THEN
      RAISE EXCEPTION 'Chỉ được sửa mức lương và lý do khi gửi lại';
    END IF;
  ELSIF (to_jsonb(NEW) - dec) IS DISTINCT FROM (to_jsonb(OLD) - dec) THEN
    RAISE EXCEPTION 'Nội dung đề xuất không được sửa';
  END IF;
  RETURN NEW;
END $function$;

CREATE FUNCTION private.v1_can_decide_raise(_store uuid, _employee uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT private.is_owner() OR (private.v1_store_active(_store)
    AND private.v1_role_exact(_store, ARRAY['partner']::public.app_role[])
    AND EXISTS (SELECT 1 FROM public.employees e WHERE e.id=_employee AND e.store_id=_store
                AND e.user_id IS DISTINCT FROM auth.uid())
    AND private.v1_employee_rank(_employee) < 40) $$;
REVOKE ALL ON FUNCTION private.v1_can_decide_raise(uuid,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.v1_can_decide_raise(uuid,uuid) TO authenticated;

DROP FUNCTION public.brewsip_decide_raise(uuid, boolean, text, date);
CREATE FUNCTION public.brewsip_decide_raise(_id uuid, _action text, _note text, _effective date)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE p public.raise_proposals%ROWTYPE; note text := nullif(btrim(coalesce(_note,'')),'');
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  SELECT * INTO p FROM public.raise_proposals WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_can_decide_raise(p.store_id, p.employee_id) THEN
    RAISE EXCEPTION 'Chỉ Owner hoặc Partner của cửa hàng được duyệt tăng lương' USING ERRCODE='42501';
  END IF;
  IF p.status<>'pending' THEN RAISE EXCEPTION 'Đề xuất không còn chờ duyệt'; END IF;
  IF p.proposed_by = auth.uid() AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt đề xuất của chính mình'; END IF;
  IF _action NOT IN ('approve','reject','request_changes') THEN RAISE EXCEPTION 'Quyết định không hợp lệ'; END IF;
  IF _action<>'approve' AND note IS NULL THEN RAISE EXCEPTION 'Cần lý do khi từ chối hoặc yêu cầu chỉnh sửa'; END IF;
  IF _action='approve' THEN
    PERFORM 1 FROM public.employees WHERE id=p.employee_id AND status='active' FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Nhân viên không còn làm việc'; END IF;
    PERFORM set_config('brewsip.comp_source', 'raise', true);
    PERFORM set_config('brewsip.comp_effective', coalesce(_effective, current_date)::text, true);
    PERFORM set_config('brewsip.comp_note', coalesce(note, 'Duyệt đề xuất tăng lương'), true);
    PERFORM set_config('brewsip.comp_raise', p.id::text, true);
    INSERT INTO public.employee_compensation(employee_id, base_salary, hourly_rate)
    VALUES (p.employee_id, p.proposed_base_salary, p.proposed_hourly_rate)
    ON CONFLICT (employee_id) DO UPDATE SET
      base_salary=coalesce(EXCLUDED.base_salary, public.employee_compensation.base_salary),
      hourly_rate=coalesce(EXCLUDED.hourly_rate, public.employee_compensation.hourly_rate);
    PERFORM set_config('brewsip.comp_source', '', true);
    PERFORM set_config('brewsip.comp_effective', '', true);
    PERFORM set_config('brewsip.comp_note', '', true);
    PERFORM set_config('brewsip.comp_raise', '', true);
  END IF;
  UPDATE public.raise_proposals SET
    status=CASE _action WHEN 'approve' THEN 'approved' WHEN 'reject' THEN 'rejected' ELSE 'changes_requested' END,
    decided_by=auth.uid(), decided_at=now(), decision_note=note,
    decided_role=CASE WHEN private.is_owner() THEN 'owner' ELSE 'partner' END,
    effective_date=CASE WHEN _action='approve' THEN coalesce(_effective, current_date) END
  WHERE id=_id;
END $function$;

CREATE FUNCTION public.brewsip_resubmit_raise(_id uuid, _base numeric, _hourly numeric, _reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE p public.raise_proposals%ROWTYPE; c public.employee_compensation%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  SELECT * INTO p FROM public.raise_proposals WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR p.proposed_by<>auth.uid() OR NOT private.v1_raise_can_propose(p.store_id) THEN
    RAISE EXCEPTION 'Chỉ người đề xuất được sửa và gửi lại' USING ERRCODE='42501'; END IF;
  IF p.status<>'changes_requested' THEN RAISE EXCEPTION 'Đề xuất không ở trạng thái yêu cầu chỉnh sửa'; END IF;
  IF _base IS NULL AND _hourly IS NULL THEN RAISE EXCEPTION 'Nhập mức lương đề xuất'; END IF;
  IF length(btrim(coalesce(_reason,''))) NOT BETWEEN 1 AND 2000 THEN RAISE EXCEPTION 'Cần lý do đề xuất'; END IF;
  SELECT * INTO c FROM public.employee_compensation WHERE employee_id=p.employee_id;
  UPDATE public.raise_proposals SET status='pending', proposed_base_salary=_base, proposed_hourly_rate=_hourly,
    reason=btrim(_reason), facts=private.v1_raise_facts(p.employee_id),
    current_base_salary=c.base_salary, current_hourly_rate=c.hourly_rate,
    decided_by=NULL, decided_at=NULL, decided_role=NULL, effective_date=NULL
  WHERE id=_id;
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_cancel_raise(_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  IF NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  UPDATE public.raise_proposals SET status='cancelled', decided_by=auth.uid(), decided_at=now(),
    decided_role=CASE WHEN private.is_owner() THEN 'owner' ELSE private.v1_user_role_at(auth.uid(), store_id) END
  WHERE id=_id AND status IN ('pending','changes_requested') AND (proposed_by=auth.uid() OR private.is_owner());
  IF NOT FOUND THEN RAISE EXCEPTION 'Chỉ người đề xuất hoặc Owner hủy được đề xuất đang mở'; END IF;
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_propose_raise(_employee uuid, _base numeric, _hourly numeric, _reason text)
 RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE e public.employees%ROWTYPE; c public.employee_compensation%ROWTYPE; r uuid;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  SELECT * INTO e FROM public.employees WHERE id=_employee FOR UPDATE;
  IF NOT FOUND OR e.status<>'active' OR NOT private.v1_raise_can_propose(e.store_id) THEN RAISE EXCEPTION 'Chỉ Quản lý, Partner, Operating Partner hoặc Owner được đề xuất tăng lương cho nhân viên đang làm' USING ERRCODE='42501'; END IF;
  IF e.user_id=auth.uid() THEN RAISE EXCEPTION 'Không tự đề xuất tăng lương cho chính mình' USING ERRCODE='42501'; END IF;
  IF _base IS NULL AND _hourly IS NULL THEN RAISE EXCEPTION 'Nhập mức lương đề xuất'; END IF;
  IF length(btrim(coalesce(_reason,''))) NOT BETWEEN 1 AND 2000 THEN RAISE EXCEPTION 'Cần lý do đề xuất'; END IF;
  IF EXISTS (SELECT 1 FROM public.raise_proposals WHERE employee_id=_employee AND status IN ('pending','changes_requested')) THEN RAISE EXCEPTION 'Nhân viên này đã có đề xuất đang mở'; END IF;
  SELECT * INTO c FROM public.employee_compensation WHERE employee_id=_employee;
  INSERT INTO public.raise_proposals(employee_id, store_id, employee_name, proposed_by, current_base_salary, current_hourly_rate, proposed_base_salary, proposed_hourly_rate, reason, facts)
  VALUES (e.id, e.store_id, e.full_name, auth.uid(), c.base_salary, c.hourly_rate, _base, _hourly, btrim(_reason), private.v1_raise_facts(e.id))
  RETURNING id INTO r;
  RETURN r;
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_raise_candidates(_store uuid DEFAULT NULL::uuid)
 RETURNS TABLE(employee_id uuid, full_name text, employee_code text, store_id uuid, employment_type text, base_salary numeric, hourly_rate numeric, pay_visible boolean, facts jsonb, pending_id uuid)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT e.id, e.full_name, e.employee_code, e.store_id, e.employment_type::text,
    CASE WHEN private.can_view_compensation(e.id) THEN c.base_salary END,
    CASE WHEN private.can_view_compensation(e.id) THEN c.hourly_rate END,
    private.can_view_compensation(e.id),
    private.v1_raise_facts(e.id),
    (SELECT r.id FROM public.raise_proposals r WHERE r.employee_id=e.id AND r.status IN ('pending','changes_requested') LIMIT 1)
  FROM public.employees e LEFT JOIN public.employee_compensation c ON c.employee_id=e.id
  WHERE e.status='active' AND (_store IS NULL OR e.store_id=_store) AND private.v1_raise_can_propose(e.store_id)
    AND (e.user_id IS DISTINCT FROM auth.uid() OR private.is_owner())
  ORDER BY e.full_name, e.id LIMIT 500
$function$;

DROP FUNCTION public.brewsip_raise_proposals(uuid, text, integer);
CREATE FUNCTION public.brewsip_raise_proposals(_store uuid DEFAULT NULL::uuid, _status text DEFAULT NULL::text, _page integer DEFAULT 1)
 RETURNS TABLE(id uuid, employee_id uuid, employee_name text, store_id uuid, proposed_by uuid, proposed_by_name text,
   current_base_salary numeric, current_hourly_rate numeric, proposed_base_salary numeric, proposed_hourly_rate numeric,
   pay_visible boolean, reason text, facts jsonb, status text, decided_by uuid, decided_by_name text, decided_role text,
   decided_at timestamp with time zone, decision_note text, effective_date date, created_at timestamp with time zone,
   can_decide boolean, total bigint)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT r.id, r.employee_id, r.employee_name, r.store_id, r.proposed_by, private.v1_person_label(r.proposed_by),
    CASE WHEN private.can_view_compensation(r.employee_id) THEN r.current_base_salary END,
    CASE WHEN private.can_view_compensation(r.employee_id) THEN r.current_hourly_rate END,
    CASE WHEN private.can_view_compensation(r.employee_id) OR r.proposed_by=auth.uid() THEN r.proposed_base_salary END,
    CASE WHEN private.can_view_compensation(r.employee_id) OR r.proposed_by=auth.uid() THEN r.proposed_hourly_rate END,
    private.can_view_compensation(r.employee_id) OR r.proposed_by=auth.uid(),
    r.reason, r.facts, r.status, r.decided_by, private.v1_person_label(r.decided_by), r.decided_role,
    r.decided_at, r.decision_note, r.effective_date, r.created_at,
    r.status='pending' AND private.v1_can_decide_raise(r.store_id, r.employee_id)
      AND (r.proposed_by IS DISTINCT FROM auth.uid() OR private.is_owner()),
    count(*) OVER ()
  FROM public.raise_proposals r
  WHERE private.is_active_user() AND (private.is_owner() OR private.v1_raise_can_propose(r.store_id))
    AND (_store IS NULL OR r.store_id=_store) AND (_status IS NULL OR r.status=_status)
    AND (r.employee_id NOT IN (SELECT e.id FROM public.employees e WHERE e.user_id=auth.uid()) OR private.is_owner())
  ORDER BY (r.status IN ('pending','changes_requested')) DESC, r.created_at DESC, r.id
  OFFSET (greatest(least(_page,10000),1)-1)*20 LIMIT 20
$function$;

CREATE OR REPLACE FUNCTION public.brewsip_raise_contract() RETURNS integer LANGUAGE sql IMMUTABLE SET search_path TO '' AS $function$ SELECT 6 $function$;

-- ───────────────────────── D. KPI & bonus ─────────────────────────
ALTER TABLE public.revenue_kpis ADD COLUMN target_decided_role text, ADD COLUMN split_decided_role text;
ALTER TABLE public.revenue_kpis DROP CONSTRAINT revenue_kpis_target_status_check;
ALTER TABLE public.revenue_kpis ADD CONSTRAINT revenue_kpis_target_status_check
  CHECK (target_status IN ('draft','pending','approved','rejected','changes_requested'));
ALTER TABLE public.revenue_kpis DROP CONSTRAINT revenue_kpis_split_status_check;
ALTER TABLE public.revenue_kpis ADD CONSTRAINT revenue_kpis_split_status_check
  CHECK (split_status IN ('none','draft','submitted','approved','rejected','changes_requested'));
UPDATE public.revenue_kpis SET target_decided_role = CASE WHEN EXISTS (SELECT 1 FROM public.user_roles u WHERE u.user_id=target_decided_by AND u.role='owner') THEN 'owner' ELSE 'operating_partner' END
  WHERE target_decided_by IS NOT NULL;
UPDATE public.revenue_kpis SET split_decided_role = CASE WHEN EXISTS (SELECT 1 FROM public.user_roles u WHERE u.user_id=split_decided_by AND u.role='owner') THEN 'owner' ELSE 'operating_partner' END
  WHERE split_decided_by IS NOT NULL;

DROP FUNCTION public.brewsip_kpi_set_target(uuid, text, numeric, jsonb);
CREATE FUNCTION public.brewsip_kpi_set_target(_store uuid, _month text, _target numeric, _tiers jsonb, _submit boolean DEFAULT true)
 RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE k public.revenue_kpis%ROWTYPE; clean jsonb; own boolean := private.is_owner(); r uuid; st text;
BEGIN
  IF NOT private.v1_kpi_can(_store, ARRAY['partner','manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Owner, Partner, Operating Partner hoặc Quản lý được đặt chỉ tiêu' USING ERRCODE='42501';
  END IF;
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  IF _target IS NULL OR _target < 1 THEN RAISE EXCEPTION 'Nhập chỉ tiêu doanh thu'; END IF;
  clean := private.v1_kpi_clean_tiers(_tiers);
  st := CASE WHEN NOT coalesce(_submit, true) THEN 'draft' WHEN own THEN 'approved' ELSE 'pending' END;
  SELECT * INTO k FROM public.revenue_kpis WHERE store_id=_store AND month=_month FOR UPDATE;
  IF FOUND THEN
    IF k.split_status IN ('submitted','approved') THEN RAISE EXCEPTION 'Đã chia thưởng tháng này, không sửa chỉ tiêu được'; END IF;
    IF k.target_status='approved' AND NOT own THEN RAISE EXCEPTION 'Chỉ tiêu đã được duyệt; chỉ Owner sửa được'; END IF;
    UPDATE public.revenue_kpis SET target_revenue=round(_target), tiers=clean,
      target_status=st, set_by=auth.uid(), set_at=now(),
      target_decided_by=CASE WHEN st='approved' THEN auth.uid() END, target_decided_at=CASE WHEN st='approved' THEN now() END,
      target_decided_role=CASE WHEN st='approved' THEN 'owner' END,
      target_note=CASE WHEN st='draft' THEN k.target_note END, updated_at=now()
    WHERE id=k.id RETURNING id INTO r;
  ELSE
    INSERT INTO public.revenue_kpis(store_id, month, target_revenue, tiers, target_status, set_by, target_decided_by, target_decided_at, target_decided_role)
    VALUES (_store, _month, round(_target), clean, st, auth.uid(),
      CASE WHEN st='approved' THEN auth.uid() END, CASE WHEN st='approved' THEN now() END, CASE WHEN st='approved' THEN 'owner' END)
    RETURNING id INTO r;
  END IF;
  RETURN r;
END $function$;

DROP FUNCTION public.brewsip_kpi_decide_target(uuid, boolean, text);
CREATE FUNCTION public.brewsip_kpi_decide_target(_id uuid, _action text, _note text)
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE k public.revenue_kpis%ROWTYPE; note text := nullif(btrim(coalesce(_note,'')),'');
BEGIN
  SELECT * INTO k FROM public.revenue_kpis WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_can_approve(k.store_id) THEN RAISE EXCEPTION 'Chỉ Owner hoặc người được ủy quyền được duyệt chỉ tiêu' USING ERRCODE='42501'; END IF;
  IF k.target_status<>'pending' THEN RAISE EXCEPTION 'Chỉ tiêu không còn chờ duyệt'; END IF;
  IF k.set_by = auth.uid() AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt chỉ tiêu do chính mình đề xuất'; END IF;
  IF _action NOT IN ('approve','reject','request_changes') THEN RAISE EXCEPTION 'Quyết định không hợp lệ'; END IF;
  IF _action<>'approve' AND note IS NULL THEN RAISE EXCEPTION 'Cần lý do khi từ chối hoặc yêu cầu chỉnh sửa'; END IF;
  UPDATE public.revenue_kpis SET
    target_status=CASE _action WHEN 'approve' THEN 'approved' WHEN 'reject' THEN 'rejected' ELSE 'changes_requested' END,
    target_decided_by=auth.uid(), target_decided_at=now(), target_note=note,
    target_decided_role=CASE WHEN private.is_owner() THEN 'owner' ELSE 'operating_partner' END, updated_at=now()
  WHERE id=_id;
END $function$;

DROP FUNCTION public.brewsip_kpi_decide_split(uuid, boolean, text);
CREATE FUNCTION public.brewsip_kpi_decide_split(_id uuid, _action text, _note text)
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE k public.revenue_kpis%ROWTYPE; note text := nullif(btrim(coalesce(_note,'')),'');
BEGIN
  SELECT * INTO k FROM public.revenue_kpis WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_can_approve(k.store_id) THEN RAISE EXCEPTION 'Chỉ Owner hoặc người được ủy quyền được duyệt chia thưởng' USING ERRCODE='42501'; END IF;
  IF k.split_status<>'submitted' THEN RAISE EXCEPTION 'Bảng chia thưởng không còn chờ duyệt'; END IF;
  IF k.split_by = auth.uid() AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt bảng chia thưởng do chính mình lập'; END IF;
  IF _action NOT IN ('approve','reject','request_changes') THEN RAISE EXCEPTION 'Quyết định không hợp lệ'; END IF;
  IF _action<>'approve' AND note IS NULL THEN RAISE EXCEPTION 'Cần lý do khi từ chối hoặc yêu cầu chỉnh sửa'; END IF;
  UPDATE public.revenue_kpis SET
    split_status=CASE _action WHEN 'approve' THEN 'approved' WHEN 'reject' THEN 'rejected' ELSE 'changes_requested' END,
    split_decided_by=auth.uid(), split_decided_at=now(), split_note=note,
    split_decided_role=CASE WHEN private.is_owner() THEN 'owner' ELSE 'operating_partner' END, updated_at=now()
  WHERE id=_id;
END $function$;

-- R4: the store pool goes only to Trưởng ca / Nhân viên (rank < Quản lý).
CREATE OR REPLACE FUNCTION public.brewsip_kpi_save_split(_id uuid, _shares jsonb, _submit boolean)
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE k public.revenue_kpis%ROWTYPE; pool numeric; total numeric; own boolean := private.is_owner();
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
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(_shares) x JOIN public.employees e ON e.id::text = x->>'employee_id'
             WHERE private.v1_employee_rank(e.id) >= 30) THEN
    RAISE EXCEPTION 'Quản lý, Operating Partner, Partner và Owner không được chia quỹ thưởng cửa hàng';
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
  UPDATE public.revenue_kpis SET split_status=CASE WHEN _submit AND own THEN 'approved' WHEN _submit THEN 'submitted' ELSE 'draft' END,
    split_by=auth.uid(), split_at=now(),
    split_decided_by=CASE WHEN _submit AND own THEN auth.uid() END,
    split_decided_at=CASE WHEN _submit AND own THEN now() END,
    split_decided_role=CASE WHEN _submit AND own THEN 'owner' END,
    split_note=CASE WHEN _submit THEN NULL ELSE k.split_note END, updated_at=now()
  WHERE id=_id;
END $function$;

CREATE OR REPLACE FUNCTION public.brewsip_kpi_month(_month text, _store uuid DEFAULT NULL::uuid)
 RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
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
    'kpi', CASE WHEN k.id IS NULL THEN NULL
      WHEN v.view IN ('full','leader') THEN to_jsonb(k) || jsonb_build_object(
        'reached', private.v1_kpi_reached(k.target_revenue, k.actual_revenue, k.tiers),
        'set_by_name', private.v1_person_label(k.set_by),
        'target_decided_by_name', private.v1_person_label(k.target_decided_by),
        'split_by_name', private.v1_person_label(k.split_by),
        'split_decided_by_name', private.v1_person_label(k.split_decided_by))
      WHEN k.target_status='approved' THEN jsonb_build_object(
        'id', k.id, 'store_id', k.store_id, 'month', k.month, 'target_revenue', k.target_revenue, 'tiers', k.tiers,
        'target_status', k.target_status, 'split_status', k.split_status,
        'target_decided_by_name', private.v1_person_label(k.target_decided_by), 'target_decided_role', k.target_decided_role,
        'target_decided_at', k.target_decided_at,
        'reached', private.v1_kpi_reached(k.target_revenue, k.actual_revenue, k.tiers))
      ELSE NULL END,
    'shares', coalesce((SELECT jsonb_agg(jsonb_build_object('employee_id', b.employee_id, 'employee_name', b.employee_name, 'amount', b.amount, 'deduction', b.deduction, 'note', b.note) ORDER BY b.employee_name)
      FROM public.revenue_bonus_shares b JOIN public.employees e ON e.id=b.employee_id
      WHERE b.kpi_id=k.id AND (v.view='full' OR (e.user_id=auth.uid() AND k.split_status='approved'))), '[]'::jsonb),
    'staff', coalesce((SELECT jsonb_agg(jsonb_build_object('employee_id', e.id, 'full_name', e.full_name, 'position', e.position,
        'birthday', coalesce(extract(month FROM e.date_of_birth)::int = split_part(_month,'-',2)::int, false),
        'birth_day', extract(day FROM e.date_of_birth)::int,
        'eligible', private.v1_employee_rank(e.id) < 30,
        'self', e.user_id = auth.uid()) ORDER BY e.full_name)
      FROM public.employees e WHERE e.store_id=v.id AND e.status='active' AND (v.view='full' OR e.user_id=auth.uid())), '[]'::jsonb)
  ) ORDER BY v.store_name), '[]'::jsonb)
  FROM v LEFT JOIN public.revenue_kpis k ON k.store_id=v.id AND k.month=_month
$function$;

-- N5: the caller's own approved revenue bonuses, newest first.
CREATE FUNCTION public.brewsip_my_bonus_history() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT coalesce(jsonb_agg(x ORDER BY x->>'month' DESC), '[]'::jsonb) FROM (
    SELECT jsonb_build_object('month', k.month, 'store_name', s.store_name, 'amount', b.amount,
      'deduction', b.deduction, 'note', b.note, 'approved_at', k.split_decided_at) x
    FROM public.revenue_bonus_shares b
    JOIN public.employees e ON e.id=b.employee_id AND e.user_id=auth.uid()
    JOIN public.revenue_kpis k ON k.id=b.kpi_id AND k.split_status='approved'
    JOIN public.stores s ON s.id=k.store_id
    WHERE private.is_active_user()
    ORDER BY k.month DESC LIMIT 36) q $$;

CREATE OR REPLACE FUNCTION public.brewsip_kpi_contract() RETURNS integer LANGUAGE sql IMMUTABLE SET search_path TO '' AS $function$ SELECT 8 $function$;

-- ───────────────────────── E. Training approval states ─────────────────────────
ALTER TABLE public.training_materials
  ADD COLUMN review_note text CHECK (review_note IS NULL OR length(review_note) <= 2000),
  ADD COLUMN reviewed_by uuid, ADD COLUMN reviewed_at timestamptz;
ALTER TABLE public.training_materials DROP CONSTRAINT training_materials_status_check;
ALTER TABLE public.training_materials ADD CONSTRAINT training_materials_status_check
  CHECK (status IN ('draft','review','published','archived','rejected','changes_requested'));

DO $$ DECLARE d text; BEGIN
  -- Review columns never bump the revision (v1_guard_content).
  d := pg_get_functiondef('private.v1_guard_content()'::regprocedure);
  d := replace(d, $q$(to_jsonb(NEW)-'status'-'sort_order'-'updated_at'-'revision'-'submitted_by'-'approved_by'-'approved_at')$q$,
                  $q$(to_jsonb(NEW)-'status'-'sort_order'-'updated_at'-'revision'-'submitted_by'-'approved_by'-'approved_at'-'review_note'-'reviewed_by'-'reviewed_at')$q$);
  d := replace(d, $q$(to_jsonb(OLD)-'status'-'sort_order'-'updated_at'-'revision'-'submitted_by'-'approved_by'-'approved_at')$q$,
                  $q$(to_jsonb(OLD)-'status'-'sort_order'-'updated_at'-'revision'-'submitted_by'-'approved_by'-'approved_at'-'review_note'-'reviewed_by'-'reviewed_at')$q$);
  IF position('review_note' IN d) = 0 THEN RAISE EXCEPTION 'v1_guard_content patch did not apply'; END IF;
  EXECUTE d;
END $$;

CREATE OR REPLACE FUNCTION private.v1_training_review() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE changed boolean; author boolean;
BEGIN
  IF auth.uid() IS NULL THEN RETURN NEW; END IF;
  changed := TG_OP='INSERT' OR (to_jsonb(NEW)-'status'-'sort_order'-'updated_at'-'revision'-'submitted_by'-'approved_by'-'approved_at'-'review_note'-'reviewed_by'-'reviewed_at')
    IS DISTINCT FROM (to_jsonb(OLD)-'status'-'sort_order'-'updated_at'-'revision'-'submitted_by'-'approved_by'-'approved_at'-'review_note'-'reviewed_by'-'reviewed_at');
  author := TG_OP='INSERT' OR auth.uid() = OLD.submitted_by OR auth.uid() = OLD.created_by;
  IF NEW.status IN ('rejected','changes_requested') AND (TG_OP='INSERT' OR OLD.status IS DISTINCT FROM NEW.status) THEN
    IF TG_OP='INSERT' OR OLD.status<>'review' THEN RAISE EXCEPTION 'Chỉ tài liệu đang chờ duyệt mới được từ chối hoặc yêu cầu chỉnh sửa'; END IF;
    IF NOT private.v1_can_approve(NEW.store_id) THEN RAISE EXCEPTION 'Cần Owner hoặc người được ủy quyền'; END IF;
    IF author AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt tài liệu do chính mình soạn.'; END IF;
    IF changed THEN RAISE EXCEPTION 'Người duyệt không sửa nội dung khi trả lại'; END IF;
    IF length(btrim(coalesce(NEW.review_note,''))) = 0 THEN RAISE EXCEPTION 'Cần lý do khi từ chối hoặc yêu cầu chỉnh sửa'; END IF;
    NEW.reviewed_by := auth.uid(); NEW.reviewed_at := now();
    NEW.submitted_by := OLD.submitted_by; NEW.approved_by := NULL; NEW.approved_at := NULL;
    RETURN NEW;
  END IF;
  -- The reason is written only together with a decision.
  IF TG_OP='UPDATE' THEN
    NEW.review_note := OLD.review_note; NEW.reviewed_by := OLD.reviewed_by; NEW.reviewed_at := OLD.reviewed_at;
  ELSE
    NEW.review_note := NULL; NEW.reviewed_by := NULL; NEW.reviewed_at := NULL;
  END IF;
  IF NEW.status='published' AND (changed OR OLD.status<>'published') THEN
    IF NOT private.v1_can_approve(NEW.store_id) THEN
      RAISE EXCEPTION 'Tài liệu cần Owner hoặc người được ủy quyền duyệt. Hãy chọn "Gửi duyệt".';
    END IF;
    IF NOT private.is_owner() AND (author OR changed) THEN
      RAISE EXCEPTION 'Không được tự duyệt tài liệu do chính mình soạn.';
    END IF;
    NEW.approved_by := auth.uid(); NEW.approved_at := now(); NEW.reviewed_by := auth.uid(); NEW.reviewed_at := now();
  ELSIF NEW.status='review' AND (changed OR TG_OP='INSERT' OR OLD.status<>'review') THEN
    NEW.submitted_by := auth.uid(); NEW.approved_by := NULL; NEW.approved_at := NULL;
  ELSIF TG_OP='UPDATE' THEN
    NEW.submitted_by := OLD.submitted_by; NEW.approved_by := OLD.approved_by; NEW.approved_at := OLD.approved_at;
  ELSE
    NEW.submitted_by := NULL; NEW.approved_by := NULL; NEW.approved_at := NULL;
  END IF;
  RETURN NEW;
END $function$;

CREATE FUNCTION public.brewsip_training_decide(_id uuid, _action text, _note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE m public.training_materials%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  SELECT * INTO m FROM public.training_materials WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_can_approve(m.store_id) THEN RAISE EXCEPTION 'Cần Owner hoặc người được ủy quyền' USING ERRCODE='42501'; END IF;
  IF _action NOT IN ('reject','request_changes') THEN RAISE EXCEPTION 'Quyết định không hợp lệ'; END IF;
  UPDATE public.training_materials SET status=CASE _action WHEN 'reject' THEN 'rejected' ELSE 'changes_requested' END,
    review_note=nullif(btrim(coalesce(_note,'')),'') WHERE id=_id;
END $$;

-- ───────────────────────── F. Violations: no report against a superior ─────────────────────────
DO $$ DECLARE d text; BEGIN
  d := pg_get_functiondef('private.v1_guard_violation()'::regprocedure);
  d := replace(d, $q$RAISE EXCEPTION 'Report permission required'; END IF;$q$,
    $q$RAISE EXCEPTION 'Report permission required'; END IF;
  IF private.v1_employee_rank(NEW.employee_id) > private.v1_my_rank(NEW.store_id) THEN RAISE EXCEPTION 'Cấp dưới không được lập biên bản vi phạm đối với cấp trên'; END IF;$q$);
  IF position('Cấp dưới' IN d) = 0 THEN RAISE EXCEPTION 'v1_guard_violation patch did not apply'; END IF;
  EXECUTE d;
END $$;

-- Employees of a store the caller may report (same or lower rank), for the report form.
CREATE FUNCTION public.brewsip_reportable_employees(_store uuid) RETURNS SETOF uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT e.id FROM public.employees e
  WHERE e.store_id=_store AND e.status='active'
    AND private.has_store_role(_store, ARRAY['manager','shift_leader']::public.app_role[])
    AND private.v1_employee_rank(e.id) <= private.v1_my_rank(_store) $$;

-- ───────────────────────── G. Checklist: only leaders close a shift ─────────────────────────
DO $$ DECLARE d text; BEGIN
  d := pg_get_functiondef('private.v1_guard_history()'::regprocedure);
  d := replace(d, $q$   IF NEW.status='completed' THEN
    IF EXISTS$q$, $q$   IF NEW.status='completed' THEN
    IF NOT private.has_store_role(OLD.store_id, ARRAY['manager','shift_leader']::public.app_role[]) THEN RAISE EXCEPTION 'Chỉ Trưởng ca hoặc Quản lý được xác nhận hoàn thành và đóng ca'; END IF;
    IF EXISTS$q$);
  IF position('đóng ca' IN d) = 0 THEN RAISE EXCEPTION 'v1_guard_history patch did not apply'; END IF;
  EXECUTE d;
END $$;

-- ───────────────────────── H. Names ─────────────────────────
CREATE OR REPLACE FUNCTION public.brewsip_person_names(_ids uuid[])
 RETURNS TABLE(user_id uuid, full_name text) LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT e.user_id, e.full_name FROM public.employees e
  WHERE private.is_active_user() AND e.user_id = ANY(_ids[1:200])
    AND (e.user_id=auth.uid() OR private.has_store_access(e.store_id))
  UNION ALL
  SELECT r.user_id, 'Chủ thương hiệu' FROM public.user_roles r
  WHERE private.is_active_user() AND r.role='owner' AND r.user_id = ANY(_ids[1:200])
    AND NOT EXISTS (SELECT 1 FROM public.employees e WHERE e.user_id=r.user_id)
$function$;

-- ───────────────────────── Grants for new public RPCs ─────────────────────────
REVOKE ALL ON FUNCTION public.brewsip_set_compensation(uuid,numeric,numeric,date,text), public.brewsip_compensation(uuid),
  public.brewsip_decide_raise(uuid,text,text,date), public.brewsip_resubmit_raise(uuid,numeric,numeric,text),
  public.brewsip_raise_proposals(uuid,text,integer), public.brewsip_kpi_set_target(uuid,text,numeric,jsonb,boolean),
  public.brewsip_kpi_decide_target(uuid,text,text), public.brewsip_kpi_decide_split(uuid,text,text),
  public.brewsip_my_bonus_history(), public.brewsip_training_decide(uuid,text,text), public.brewsip_reportable_employees(uuid)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brewsip_set_compensation(uuid,numeric,numeric,date,text), public.brewsip_compensation(uuid),
  public.brewsip_decide_raise(uuid,text,text,date), public.brewsip_resubmit_raise(uuid,numeric,numeric,text),
  public.brewsip_raise_proposals(uuid,text,integer), public.brewsip_kpi_set_target(uuid,text,numeric,jsonb,boolean),
  public.brewsip_kpi_decide_target(uuid,text,text), public.brewsip_kpi_decide_split(uuid,text,text),
  public.brewsip_my_bonus_history(), public.brewsip_training_decide(uuid,text,text), public.brewsip_reportable_employees(uuid)
  TO authenticated;
REVOKE ALL ON FUNCTION private.v1_comp_history(), private.v1_comp_history_guard() FROM PUBLIC, anon, authenticated;

COMMIT;
