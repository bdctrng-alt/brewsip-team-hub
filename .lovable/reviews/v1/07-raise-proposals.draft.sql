-- V1 DRAFT 07 — XÉT TĂNG LƯƠNG (raise proposals). Order: … → 06 → 07. Staging first.
-- Business rule chosen by the Owner (2026-12-10): a store Manager proposes a new pay level with a
-- reason; the page shows seniority, training, checklist contributions and monthly reviews, never
-- violations (violations affect KPI points only, never pay). Only an active Owner approves; approval
-- writes employee_compensation in the same transaction. Proposals are append-only history.
BEGIN;
DO $$ BEGIN
  IF to_regprocedure('public.brewsip_admin_contract()') IS NULL OR to_regprocedure('private.v1_employee_metrics(uuid,date,date)') IS NULL THEN
    RAISE EXCEPTION 'V1 01..06 are required before 07';
  END IF;
  IF to_regclass('public.raise_proposals') IS NOT NULL THEN RAISE EXCEPTION '07 already applied'; END IF;
END $$;

CREATE TABLE public.raise_proposals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  employee_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  employee_name text NOT NULL,
  proposed_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  current_base_salary numeric(12,0), current_hourly_rate numeric(12,0),
  proposed_base_salary numeric(12,0) CHECK (proposed_base_salary IS NULL OR proposed_base_salary BETWEEN 0 AND 1000000000),
  proposed_hourly_rate numeric(12,0) CHECK (proposed_hourly_rate IS NULL OR proposed_hourly_rate BETWEEN 0 AND 10000000),
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 1 AND 2000),
  facts jsonb NOT NULL,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','approved','rejected','cancelled')),
  decided_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  decided_at timestamptz, decision_note text, effective_date date,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (proposed_base_salary IS NOT NULL OR proposed_hourly_rate IS NOT NULL)
);
CREATE UNIQUE INDEX raise_one_pending ON public.raise_proposals(employee_id) WHERE status='pending';
CREATE INDEX raise_store ON public.raise_proposals(store_id, created_at DESC);
CREATE INDEX raise_proposer ON public.raise_proposals(proposed_by);
CREATE INDEX raise_decider ON public.raise_proposals(decided_by);
ALTER TABLE public.raise_proposals ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.raise_proposals FROM PUBLIC, anon, authenticated, service_role;
-- Reads go through RPCs only, so current pay is masked for managers without the salary flag.
CREATE TRIGGER trg_audit_raise_proposals AFTER INSERT OR UPDATE ON public.raise_proposals FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE FUNCTION private.v1_raise_guard() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Lịch sử xét tăng lương không được xóa'; END IF;
  IF OLD.status <> 'pending' THEN RAISE EXCEPTION 'Đề xuất đã đóng, không sửa được'; END IF;
  IF (to_jsonb(NEW) - 'status' - 'decided_by' - 'decided_at' - 'decision_note' - 'effective_date')
     IS DISTINCT FROM (to_jsonb(OLD) - 'status' - 'decided_by' - 'decided_at' - 'decision_note' - 'effective_date') THEN
    RAISE EXCEPTION 'Nội dung đề xuất không được sửa';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_raise_guard BEFORE UPDATE OR DELETE ON public.raise_proposals FOR EACH ROW EXECUTE FUNCTION private.v1_raise_guard();
REVOKE ALL ON FUNCTION private.v1_raise_guard() FROM PUBLIC, anon, authenticated, service_role;

-- Facts shown to the decision makers. Violations are deliberately excluded.
CREATE FUNCTION private.v1_raise_facts(_employee uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT jsonb_build_object(
    'start_date', e.start_date,
    'months_worked', CASE WHEN e.start_date IS NULL THEN NULL ELSE (extract(year FROM age(current_date, e.start_date))*12 + extract(month FROM age(current_date, e.start_date)))::int END,
    'last_raise_date', (SELECT max(coalesce(r.effective_date, r.decided_at::date)) FROM public.raise_proposals r WHERE r.employee_id=e.id AND r.status='approved'),
    'training_assigned', (m->>'training_assigned')::int,
    'training_completed', (m->>'training_completed')::int,
    'checklist_contributions_90d', (m->>'checklist_completed_contributions')::int,
    'latest_review', (SELECT jsonb_build_object('month', p.month, 'note', left(p.note, 500)) FROM public.performance_reviews p WHERE p.employee_id=e.id ORDER BY p.month DESC, p.revision DESC LIMIT 1))
  FROM public.employees e, LATERAL private.v1_employee_metrics(e.id, current_date-90, current_date) m
  WHERE e.id=_employee
$$;
REVOKE ALL ON FUNCTION private.v1_raise_facts(uuid) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION private.v1_raise_can_propose(_store uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.v1_store_active(_store) AND private.has_store_role(_store, ARRAY['manager']::public.app_role[])
$$;
REVOKE ALL ON FUNCTION private.v1_raise_can_propose(uuid) FROM PUBLIC, anon, authenticated, service_role;

-- Candidates: active employees of stores the caller manages (Owner: all), with facts and pay
-- (pay only for Owner or a Manager with the store's salary flag).
CREATE FUNCTION public.brewsip_raise_candidates(_store uuid DEFAULT NULL)
RETURNS TABLE(employee_id uuid, full_name text, employee_code text, store_id uuid, employment_type text, base_salary numeric, hourly_rate numeric, pay_visible boolean, facts jsonb, pending_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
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
$$;

CREATE FUNCTION public.brewsip_raise_proposals(_store uuid DEFAULT NULL, _status text DEFAULT NULL, _page int DEFAULT 1)
RETURNS TABLE(id uuid, employee_id uuid, employee_name text, store_id uuid, proposed_by uuid, current_base_salary numeric, current_hourly_rate numeric, proposed_base_salary numeric, proposed_hourly_rate numeric, reason text, facts jsonb, status text, decided_by uuid, decided_at timestamptz, decision_note text, effective_date date, created_at timestamptz, total bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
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
$$;

CREATE FUNCTION public.brewsip_propose_raise(_employee uuid, _base numeric, _hourly numeric, _reason text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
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
END $$;

CREATE FUNCTION public.brewsip_decide_raise(_id uuid, _approve boolean, _note text, _effective date) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE p public.raise_proposals%ROWTYPE;
BEGIN
  PERFORM private.v1_require_owner();
  SELECT * INTO p FROM public.raise_proposals WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR p.status<>'pending' THEN RAISE EXCEPTION 'Đề xuất không còn chờ duyệt'; END IF;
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
END $$;

CREATE FUNCTION public.brewsip_cancel_raise(_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF NOT private.is_active_user() THEN RAISE EXCEPTION 'Cần tài khoản đang hoạt động' USING ERRCODE='42501'; END IF;
  UPDATE public.raise_proposals SET status='cancelled', decided_by=auth.uid(), decided_at=now()
  WHERE id=_id AND status='pending' AND (proposed_by=auth.uid() OR private.is_owner());
  IF NOT FOUND THEN RAISE EXCEPTION 'Chỉ người đề xuất hoặc Owner hủy được đề xuất đang chờ'; END IF;
END $$;

CREATE FUNCTION public.brewsip_raise_contract() RETURNS int LANGUAGE sql IMMUTABLE SET search_path='' AS $$ SELECT 5 $$;

DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['brewsip_raise_candidates(uuid)','brewsip_raise_proposals(uuid,text,int)',
    'brewsip_propose_raise(uuid,numeric,numeric,text)','brewsip_decide_raise(uuid,boolean,text,date)',
    'brewsip_cancel_raise(uuid)','brewsip_raise_contract()'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, service_role', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
  END LOOP;
END $$;
COMMIT;
