-- V1 DRAFT 09 — KPI DOANH THU & THƯỞNG. Order: … → 08 → 09. Staging first.
-- Business rule chosen by the Owner (2026-12-10):
--  * Each store has a monthly revenue target with bonus tiers (e.g. 90% / 100% / 120%); each tier
--    is ONE bonus pool for the whole store.
--  * A Partner (or the Owner) sets the target and tiers; the Owner approves. An Owner's own target
--    is approved at once.
--  * Revenue is entered by hand (no POS link) by a Partner, Manager or the Owner.
--  * A Manager or Partner splits the reached pool between staff; the Owner approves the split.
--  * Later (NOT built here): violation points reduce each person's month-end bonus. The
--    `deduction` column is reserved for that and stays 0 for now.
-- Tables have no client grants: everything goes through the RPCs below.
BEGIN;
DO $$ BEGIN
  IF to_regclass('public.raise_proposals') IS NULL THEN RAISE EXCEPTION 'V1 07 is required before 09'; END IF;
  IF to_regclass('public.revenue_kpis') IS NOT NULL THEN RAISE EXCEPTION '09 already applied'; END IF;
END $$;

CREATE TABLE public.revenue_kpis (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  month text NOT NULL CHECK (month ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  target_revenue numeric(14,0) NOT NULL CHECK (target_revenue BETWEEN 1 AND 100000000000),
  tiers jsonb NOT NULL,
  target_status text NOT NULL CHECK (target_status IN ('pending','approved','rejected')),
  set_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  set_at timestamptz NOT NULL DEFAULT now(),
  target_decided_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  target_decided_at timestamptz, target_note text,
  actual_revenue numeric(14,0) CHECK (actual_revenue IS NULL OR actual_revenue BETWEEN 0 AND 100000000000),
  actual_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT, actual_at timestamptz,
  split_status text NOT NULL DEFAULT 'none' CHECK (split_status IN ('none','draft','submitted','approved')),
  split_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT, split_at timestamptz,
  split_decided_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  split_decided_at timestamptz, split_note text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (store_id, month)
);
CREATE TABLE public.revenue_bonus_shares (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  kpi_id uuid NOT NULL REFERENCES public.revenue_kpis(id) ON DELETE RESTRICT,
  employee_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  employee_name text NOT NULL,
  amount numeric(12,0) NOT NULL CHECK (amount BETWEEN 0 AND 10000000000),
  deduction numeric(12,0) NOT NULL DEFAULT 0 CHECK (deduction >= 0),
  note text CHECK (note IS NULL OR length(note) <= 500),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (kpi_id, employee_id)
);
CREATE INDEX revenue_kpis_month ON public.revenue_kpis(month, store_id);
CREATE INDEX revenue_shares_employee ON public.revenue_bonus_shares(employee_id);
ALTER TABLE public.revenue_kpis ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.revenue_bonus_shares ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.revenue_kpis, public.revenue_bonus_shares FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER trg_audit_revenue_kpis AFTER INSERT OR UPDATE OR DELETE ON public.revenue_kpis FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER trg_audit_revenue_shares AFTER INSERT OR UPDATE OR DELETE ON public.revenue_bonus_shares FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();

CREATE FUNCTION private.v1_kpi_can(_store uuid, _roles public.app_role[]) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.is_active_user() AND private.v1_store_active(_store) AND private.has_store_role(_store, _roles)
$$;
REVOKE ALL ON FUNCTION private.v1_kpi_can(uuid, public.app_role[]) FROM PUBLIC, anon, authenticated, service_role;

-- Highest tier whose percent is reached; pool 0 when none.
CREATE FUNCTION private.v1_kpi_reached(_target numeric, _actual numeric, _tiers jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path='' AS $$
  SELECT CASE WHEN _actual IS NULL THEN NULL ELSE jsonb_build_object(
    'percent_achieved', round(_actual * 100 / _target, 1),
    'tier', (SELECT t FROM jsonb_array_elements(_tiers) t WHERE (t->>'percent')::numeric <= _actual * 100 / _target ORDER BY (t->>'percent')::numeric DESC LIMIT 1),
    'pool', coalesce((SELECT (t->>'pool')::numeric FROM jsonb_array_elements(_tiers) t WHERE (t->>'percent')::numeric <= _actual * 100 / _target ORDER BY (t->>'percent')::numeric DESC LIMIT 1), 0)) END
$$;
REVOKE ALL ON FUNCTION private.v1_kpi_reached(numeric, numeric, jsonb) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION private.v1_kpi_clean_tiers(_tiers jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path='' AS $$
DECLARE res jsonb;
BEGIN
  IF jsonb_typeof(_tiers) <> 'array' OR jsonb_array_length(_tiers) NOT BETWEEN 1 AND 10 THEN
    RAISE EXCEPTION 'Cần từ 1 đến 10 mốc thưởng';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(_tiers) t
             WHERE jsonb_typeof(t->'percent') <> 'number' OR jsonb_typeof(t->'pool') <> 'number'
                OR (t->>'percent')::numeric NOT BETWEEN 1 AND 1000 OR (t->>'pool')::numeric NOT BETWEEN 0 AND 10000000000) THEN
    RAISE EXCEPTION 'Mốc thưởng không hợp lệ: phần trăm từ 1 đến 1000, tiền thưởng từ 0';
  END IF;
  IF (SELECT count(DISTINCT (t->>'percent')::numeric) FROM jsonb_array_elements(_tiers) t) <> jsonb_array_length(_tiers) THEN
    RAISE EXCEPTION 'Các mốc phần trăm không được trùng nhau';
  END IF;
  SELECT jsonb_agg(jsonb_build_object('percent', round((t->>'percent')::numeric, 1), 'pool', round((t->>'pool')::numeric)) ORDER BY (t->>'percent')::numeric)
    INTO res FROM jsonb_array_elements(_tiers) t;
  RETURN res;
END $$;
REVOKE ALL ON FUNCTION private.v1_kpi_clean_tiers(jsonb) FROM PUBLIC, anon, authenticated, service_role;

-- One entry per visible store for the month: the KPI (or null), reached tier, shares and staff list.
CREATE FUNCTION public.brewsip_kpi_month(_month text, _store uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'store_id', s.id, 'store_name', s.store_name,
    'can_set', private.v1_kpi_can(s.id, ARRAY['partner']::public.app_role[]),
    'can_split', private.v1_kpi_can(s.id, ARRAY['partner','manager']::public.app_role[]),
    'kpi', CASE WHEN k.id IS NULL THEN NULL ELSE to_jsonb(k) || jsonb_build_object('reached', private.v1_kpi_reached(k.target_revenue, k.actual_revenue, k.tiers)) END,
    'shares', coalesce((SELECT jsonb_agg(jsonb_build_object('employee_id', b.employee_id, 'employee_name', b.employee_name, 'amount', b.amount, 'deduction', b.deduction, 'note', b.note) ORDER BY b.employee_name) FROM public.revenue_bonus_shares b WHERE b.kpi_id=k.id), '[]'::jsonb),
    'staff', coalesce((SELECT jsonb_agg(jsonb_build_object('employee_id', e.id, 'full_name', e.full_name, 'position', e.position) ORDER BY e.full_name) FROM public.employees e WHERE e.store_id=s.id AND e.status='active'), '[]'::jsonb)
  ) ORDER BY s.store_name), '[]'::jsonb)
  FROM public.stores s
  LEFT JOIN public.revenue_kpis k ON k.store_id=s.id AND k.month=_month
  WHERE _month ~ '^\d{4}-(0[1-9]|1[0-2])$' AND (_store IS NULL OR s.id=_store)
    AND private.v1_kpi_can(s.id, ARRAY['partner','manager']::public.app_role[])
$$;

CREATE FUNCTION public.brewsip_kpi_set_target(_store uuid, _month text, _target numeric, _tiers jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE k public.revenue_kpis%ROWTYPE; clean jsonb; own boolean := private.is_owner(); r uuid;
BEGIN
  IF NOT private.v1_kpi_can(_store, ARRAY['partner']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Partner hoặc Owner được đặt chỉ tiêu doanh thu' USING ERRCODE='42501';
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

CREATE FUNCTION public.brewsip_kpi_decide_target(_id uuid, _approve boolean, _note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  IF NOT _approve AND length(btrim(coalesce(_note,'')))=0 THEN RAISE EXCEPTION 'Cần lý do khi từ chối'; END IF;
  UPDATE public.revenue_kpis SET target_status=CASE WHEN _approve THEN 'approved' ELSE 'rejected' END,
    target_decided_by=auth.uid(), target_decided_at=now(), target_note=nullif(btrim(coalesce(_note,'')),''), updated_at=now()
  WHERE id=_id AND target_status='pending';
  IF NOT FOUND THEN RAISE EXCEPTION 'Chỉ tiêu không còn chờ duyệt'; END IF;
END $$;

CREATE FUNCTION public.brewsip_kpi_set_actual(_id uuid, _actual numeric) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE k public.revenue_kpis%ROWTYPE;
BEGIN
  SELECT * INTO k FROM public.revenue_kpis WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_kpi_can(k.store_id, ARRAY['partner','manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Không có quyền nhập doanh thu cửa hàng này' USING ERRCODE='42501';
  END IF;
  IF k.target_status<>'approved' THEN RAISE EXCEPTION 'Chỉ tiêu chưa được Owner duyệt'; END IF;
  IF k.split_status IN ('submitted','approved') THEN RAISE EXCEPTION 'Đã gửi chia thưởng, không sửa doanh thu được'; END IF;
  IF _actual IS NULL OR _actual < 0 THEN RAISE EXCEPTION 'Nhập doanh thu thực tế'; END IF;
  UPDATE public.revenue_kpis SET actual_revenue=round(_actual), actual_by=auth.uid(), actual_at=now(), updated_at=now() WHERE id=_id;
END $$;

-- Replace the split. _shares: [{employee_id, amount, note}]. _submit sends it to the Owner.
CREATE FUNCTION public.brewsip_kpi_save_split(_id uuid, _shares jsonb, _submit boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE k public.revenue_kpis%ROWTYPE; pool numeric; total numeric;
BEGIN
  SELECT * INTO k FROM public.revenue_kpis WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_kpi_can(k.store_id, ARRAY['partner','manager']::public.app_role[]) THEN
    RAISE EXCEPTION 'Chỉ Quản lý, Partner hoặc Owner được chia thưởng' USING ERRCODE='42501';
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
  UPDATE public.revenue_kpis SET split_status=CASE WHEN _submit THEN 'submitted' ELSE 'draft' END,
    split_by=auth.uid(), split_at=now(), split_decided_by=NULL, split_decided_at=NULL, updated_at=now()
  WHERE id=_id;
END $$;

CREATE FUNCTION public.brewsip_kpi_decide_split(_id uuid, _approve boolean, _note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  IF NOT _approve AND length(btrim(coalesce(_note,'')))=0 THEN RAISE EXCEPTION 'Cần lý do khi trả lại'; END IF;
  UPDATE public.revenue_kpis SET split_status=CASE WHEN _approve THEN 'approved' ELSE 'draft' END,
    split_decided_by=auth.uid(), split_decided_at=now(), split_note=nullif(btrim(coalesce(_note,'')),''), updated_at=now()
  WHERE id=_id AND split_status='submitted';
  IF NOT FOUND THEN RAISE EXCEPTION 'Bảng chia thưởng không còn chờ duyệt'; END IF;
END $$;

CREATE FUNCTION public.brewsip_kpi_contract() RETURNS int LANGUAGE sql IMMUTABLE SET search_path='' AS $$ SELECT 6 $$;

DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['brewsip_kpi_month(text,uuid)','brewsip_kpi_set_target(uuid,text,numeric,jsonb)',
    'brewsip_kpi_decide_target(uuid,boolean,text)','brewsip_kpi_set_actual(uuid,numeric)',
    'brewsip_kpi_save_split(uuid,jsonb,boolean)','brewsip_kpi_decide_split(uuid,boolean,text)','brewsip_kpi_contract()'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, service_role', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
  END LOOP;
END $$;
COMMIT;
