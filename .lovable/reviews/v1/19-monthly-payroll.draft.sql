-- 19 — Bảng lương tháng (phase 4). Runs after 18.
-- Owner spec (2026-12-17/18): month-end pay = hours × hourly rate + approved overtime + monthly
-- bonus + meal allowance (25.000đ for each scheduled shift of ≥ 7 hours the person checked in to).
-- Owner's answers (2026-12-18):
--   • Some staff are paid by the hour only, some have a fixed salary AND hours: main pay =
--     base_salary + hours × hourly_rate (either part may be 0).
--   • Overtime is paid at the normal hourly rate (ot_multiplier default 1, Owner-editable).
--   • Owner or the store's Partner approves (a Partner cannot approve a sheet they prepared).
--   • Hours/OT come from the saved monthly timesheet (18: "Lấy từ chấm công QR" → Lưu giờ làm).
--   • Bonus = the person's total in the store's APPROVED bonus sheet for the month, else 0.
--   • One "cộng/trừ khác" amount per person with a reason (tạm ứng, phạt hư hỏng đã thỏa thuận…).
--   • Flow like the bonus sheet: preparer saves draft → submits → Owner/Partner approves (locks)
--     or asks for changes; Owner/Partner can reopen with a reason. Staff see their own payslip
--     once approved.
-- Who prepares: Quản lý trở lên who may see salaries in that store (Owner; Partner; Manager/OP
-- with the Owner's "xem lương" flag). Each line is shown only to people allowed to see that
-- person's salary (existing can_view_compensation / can_edit_compensation). No RLS change.

CREATE TABLE public.payroll_settings (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),            -- one row, chain-wide
  meal_allowance numeric(12,0) NOT NULL DEFAULT 25000 CHECK (meal_allowance BETWEEN 0 AND 1000000),
  meal_min_hours numeric(4,2) NOT NULL DEFAULT 7 CHECK (meal_min_hours BETWEEN 0 AND 24),
  ot_multiplier numeric(4,2) NOT NULL DEFAULT 1 CHECK (ot_multiplier BETWEEN 1 AND 5),
  updated_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO public.payroll_settings DEFAULT VALUES;

CREATE TABLE public.payroll_sheets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  month text NOT NULL CHECK (month ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','submitted','approved','changes_requested')),
  settings_snapshot jsonb NOT NULL,
  bonus_status text,                                         -- status of the month's bonus sheet when computed
  prepared_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  prepared_at timestamptz NOT NULL DEFAULT now(),
  decided_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  decided_at timestamptz,
  decision_note text CHECK (decision_note IS NULL OR length(decision_note) <= 1000),
  reopened_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  reopened_at timestamptz,
  reopen_reason text CHECK (reopen_reason IS NULL OR length(reopen_reason) <= 1000),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (store_id, month)
);

CREATE TABLE public.payroll_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sheet_id uuid NOT NULL REFERENCES public.payroll_sheets(id) ON DELETE RESTRICT,
  employee_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  employee_name text NOT NULL,
  pay_type text NOT NULL CHECK (pay_type IN ('hourly','monthly','mixed','none')),
  hourly_rate numeric(12,0) NOT NULL DEFAULT 0,
  base_salary numeric(14,0) NOT NULL DEFAULT 0,
  hours numeric(6,2) NOT NULL DEFAULT 0,
  ot_hours numeric(6,2) NOT NULL DEFAULT 0,
  base_pay numeric(14,0) NOT NULL DEFAULT 0,
  ot_pay numeric(14,0) NOT NULL DEFAULT 0,
  meal_count int NOT NULL DEFAULT 0,
  meal_pay numeric(14,0) NOT NULL DEFAULT 0,
  bonus numeric(14,0) NOT NULL DEFAULT 0,
  adjust numeric(14,0) NOT NULL DEFAULT 0 CHECK (adjust BETWEEN -100000000 AND 100000000),
  adjust_reason text CHECK (adjust_reason IS NULL OR length(adjust_reason) <= 500),
  total numeric(14,0) NOT NULL DEFAULT 0,
  UNIQUE (sheet_id, employee_id),
  CHECK (adjust = 0 OR length(btrim(coalesce(adjust_reason,''))) > 0)
);

DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['payroll_settings','payroll_sheets','payroll_lines'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated, service_role', t);
    EXECUTE format('CREATE TRIGGER trg_audit_%s AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.write_audit_log()', t, t);
  END LOOP;
END $$;

-- Lines of an approved sheet never change; an approved sheet changes only through reopen.
CREATE FUNCTION private.v1_payroll_lock_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE st text;
BEGIN
  SELECT status INTO st FROM public.payroll_sheets WHERE id = coalesce(NEW.sheet_id, OLD.sheet_id);
  IF st = 'approved' THEN RAISE EXCEPTION 'Bảng lương đã chốt, không sửa được' USING ERRCODE='42501'; END IF;
  RETURN coalesce(NEW, OLD);
END $$;
CREATE TRIGGER trg_payroll_lines_lock BEFORE INSERT OR UPDATE OR DELETE ON public.payroll_lines
  FOR EACH ROW EXECUTE FUNCTION private.v1_payroll_lock_guard();

-- ───────────── helpers ─────────────
-- Approver: Owner, or the store's Partner.
CREATE FUNCTION private.v1_pay_approver(_store uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.is_owner() OR (private.v1_store_active(_store) AND private.v1_role_exact(_store, ARRAY['partner']::public.app_role[]))
$$;
CREATE FUNCTION private.v1_pay_admin(_store uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.is_owner() OR (private.v1_store_active(_store) AND (
    private.v1_role_exact(_store, ARRAY['partner']::public.app_role[])
    OR (private.is_active_user() AND EXISTS (SELECT 1 FROM public.user_store_access u
         WHERE u.user_id=auth.uid() AND u.store_id=_store AND u.role IN ('manager','operating_partner') AND u.can_view_compensation))))
$$;
CREATE FUNCTION private.v1_pay_visible(_employee uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT private.can_view_compensation(_employee) OR private.can_edit_compensation(_employee)
$$;

-- Fresh numbers for every person of the store (active, or with a timesheet that month).
CREATE FUNCTION private.v1_payroll_compute(_store uuid, _month text) RETURNS TABLE (
  employee_id uuid, employee_name text, pay_type text, hourly_rate numeric, base_salary numeric,
  hours numeric, ot_hours numeric, base_pay numeric, ot_pay numeric, meal_count int, meal_pay numeric, bonus numeric)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  WITH st AS (SELECT * FROM public.payroll_settings LIMIT 1),
  d AS (SELECT to_date(_month || '-01','YYYY-MM-DD') AS d0, (to_date(_month || '-01','YYYY-MM-DD') + interval '1 month')::date - 1 AS d1),
  ppl AS (
    SELECT e.id, e.full_name FROM public.employees e
    WHERE e.store_id=_store AND (e.status='active' OR EXISTS (SELECT 1 FROM public.monthly_timesheets t WHERE t.employee_id=e.id AND t.store_id=_store AND t.month=_month))
  ), x AS (
    SELECT p.id, p.full_name,
      coalesce(c.hourly_rate,0) AS rate, coalesce(c.base_salary,0) AS salary,
      coalesce(t.hours,0) AS hours, coalesce(t.ot_hours,0) AS ot_hours,
      (SELECT count(*)::int FROM public.schedule_assignments a
         JOIN public.schedule_weeks w ON w.id=a.week_id AND w.status='published', d
        WHERE a.employee_id=p.id AND a.store_id=_store AND a.work_date BETWEEN d.d0 AND d.d1
          AND extract(epoch FROM a.end_time - a.start_time) / 3600.0 >= (SELECT meal_min_hours FROM st)
          AND EXISTS (SELECT 1 FROM public.attendance_records r WHERE r.assignment_id=a.id AND r.check_in_at IS NOT NULL)) AS meals,
      coalesce((SELECT l.total FROM public.monthly_bonus_lines l JOIN public.monthly_bonus_sheets b ON b.id=l.sheet_id
        WHERE b.store_id=_store AND b.month=_month AND b.status='approved' AND l.employee_id=p.id), 0) AS bonus
    FROM ppl p
    LEFT JOIN public.employee_compensation c ON c.employee_id=p.id
    LEFT JOIN public.monthly_timesheets t ON t.employee_id=p.id AND t.store_id=_store AND t.month=_month
  )
  SELECT x.id, x.full_name,
    CASE WHEN x.rate > 0 AND x.salary > 0 THEN 'mixed' WHEN x.rate > 0 THEN 'hourly' WHEN x.salary > 0 THEN 'monthly' ELSE 'none' END,
    x.rate, x.salary, x.hours, x.ot_hours,
    x.salary + round(x.hours * x.rate),
    round(x.ot_hours * x.rate * (SELECT ot_multiplier FROM st)),
    x.meals, x.meals * (SELECT meal_allowance FROM st), x.bonus
  FROM x
$$;

CREATE FUNCTION private.v1_pay_line_json(l public.payroll_lines) RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT jsonb_build_object('employee_id', l.employee_id, 'full_name', l.employee_name, 'pay_type', l.pay_type,
    'hourly_rate', l.hourly_rate, 'base_salary', l.base_salary, 'hours', l.hours, 'ot_hours', l.ot_hours,
    'base_pay', l.base_pay, 'ot_pay', l.ot_pay, 'meal_count', l.meal_count, 'meal_pay', l.meal_pay, 'bonus', l.bonus,
    'adjust', l.adjust, 'adjust_reason', l.adjust_reason, 'total', l.total)
$$;

-- ───────────── settings ─────────────
CREATE FUNCTION public.brewsip_payroll_settings() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT jsonb_build_object('meal_allowance', meal_allowance, 'meal_min_hours', meal_min_hours, 'ot_multiplier', ot_multiplier,
    'can_edit', private.is_owner())
  FROM public.payroll_settings WHERE private.is_active_user()
$$;
CREATE FUNCTION public.brewsip_payroll_settings_save(_meal numeric, _min_hours numeric, _ot numeric) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM private.v1_require_owner();
  UPDATE public.payroll_settings SET meal_allowance=round(_meal), meal_min_hours=_min_hours, ot_multiplier=_ot,
    updated_by=auth.uid(), updated_at=now();
END $$;

-- ───────────── month view ─────────────
-- Saved lines when a sheet exists, else a live preview (only for preparers). Lines are filtered
-- to the people whose salary the caller may see; staff see only their own line, once approved.
CREATE FUNCTION public.brewsip_payroll_month(_store uuid, _month text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE sh public.payroll_sheets; adm boolean := private.v1_pay_admin(_store); lines jsonb;
BEGIN
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  IF NOT private.has_store_access(_store) AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không có quyền xem cửa hàng này' USING ERRCODE='42501'; END IF;
  SELECT * INTO sh FROM public.payroll_sheets WHERE store_id=_store AND month=_month;
  IF sh.id IS NOT NULL AND (adm OR sh.status='approved') THEN
    SELECT coalesce(jsonb_agg(private.v1_pay_line_json(l) ORDER BY l.employee_name), '[]') INTO lines
    FROM public.payroll_lines l WHERE l.sheet_id=sh.id AND private.v1_pay_visible(l.employee_id)
      AND (adm OR EXISTS (SELECT 1 FROM public.employees e WHERE e.id=l.employee_id AND e.user_id=auth.uid()));
  ELSIF adm THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object('employee_id', c.employee_id, 'full_name', c.employee_name, 'pay_type', c.pay_type,
      'hourly_rate', c.hourly_rate, 'base_salary', c.base_salary, 'hours', c.hours, 'ot_hours', c.ot_hours,
      'base_pay', c.base_pay, 'ot_pay', c.ot_pay, 'meal_count', c.meal_count, 'meal_pay', c.meal_pay, 'bonus', c.bonus,
      'adjust', 0, 'adjust_reason', NULL, 'total', c.base_pay + c.ot_pay + c.meal_pay + c.bonus) ORDER BY c.employee_name), '[]')
    INTO lines FROM private.v1_payroll_compute(_store, _month) c WHERE private.v1_pay_visible(c.employee_id);
  ELSE
    lines := '[]';
  END IF;
  RETURN jsonb_build_object(
    'store_id', _store, 'month', _month, 'can_prepare', adm, 'can_approve', private.v1_pay_approver(_store),
    'settings', (SELECT jsonb_build_object('meal_allowance', meal_allowance, 'meal_min_hours', meal_min_hours, 'ot_multiplier', ot_multiplier) FROM public.payroll_settings),
    'bonus_status', (SELECT status FROM public.monthly_bonus_sheets WHERE store_id=_store AND month=_month),
    'sheet', CASE WHEN sh.id IS NULL OR NOT (adm OR sh.status='approved') THEN NULL ELSE jsonb_build_object(
      'id', sh.id, 'status', sh.status, 'settings', sh.settings_snapshot, 'bonus_status', sh.bonus_status,
      'prepared_by_name', private.v1_person_label(sh.prepared_by), 'prepared_at', sh.prepared_at,
      'decided_by_name', private.v1_person_label(sh.decided_by), 'decided_at', sh.decided_at, 'decision_note', sh.decision_note,
      'reopened_by_name', private.v1_person_label(sh.reopened_by), 'reopened_at', sh.reopened_at, 'reopen_reason', sh.reopen_reason) END,
    'lines', lines);
END $$;

-- ───────────── save / submit (preparer) ─────────────
-- Recomputes every line from today's data; keeps each person's "cộng/trừ khác" unless _adjust
-- gives a new one ([{employee_id, adjust, reason}]).
CREATE FUNCTION public.brewsip_payroll_save(_store uuid, _month text, _adjust jsonb, _submit boolean) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE sh public.payroll_sheets; c record; a jsonb; adj numeric; why text;
BEGIN
  IF NOT private.v1_pay_admin(_store) THEN RAISE EXCEPTION 'Chỉ người được xem lương của cửa hàng mới lập được bảng lương' USING ERRCODE='42501'; END IF;
  IF _month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN RAISE EXCEPTION 'Tháng không hợp lệ'; END IF;
  SELECT * INTO sh FROM public.payroll_sheets WHERE store_id=_store AND month=_month FOR UPDATE;
  IF sh.id IS NOT NULL AND sh.status IN ('submitted','approved') THEN
    RAISE EXCEPTION 'Bảng lương đang chờ duyệt hoặc đã chốt, không sửa được';
  END IF;
  IF sh.id IS NULL THEN
    INSERT INTO public.payroll_sheets(store_id, month, settings_snapshot, prepared_by)
    VALUES (_store, _month, '{}'::jsonb, auth.uid()) RETURNING * INTO sh;
  END IF;
  FOR c IN SELECT * FROM private.v1_payroll_compute(_store, _month) LOOP
    a := (SELECT x FROM jsonb_array_elements(coalesce(_adjust,'[]'::jsonb)) x WHERE x->>'employee_id' = c.employee_id::text LIMIT 1);
    IF a IS NOT NULL THEN
      adj := round(coalesce((a->>'adjust')::numeric, 0)); why := nullif(btrim(coalesce(a->>'reason','')),'');
      IF adj <> 0 AND why IS NULL THEN RAISE EXCEPTION 'Cần ghi lý do cho khoản cộng/trừ của %', c.employee_name; END IF;
    ELSE
      SELECT l.adjust, l.adjust_reason INTO adj, why FROM public.payroll_lines l WHERE l.sheet_id=sh.id AND l.employee_id=c.employee_id;
      adj := coalesce(adj, 0);
    END IF;
    INSERT INTO public.payroll_lines AS l (sheet_id, employee_id, employee_name, pay_type, hourly_rate, base_salary, hours, ot_hours,
      base_pay, ot_pay, meal_count, meal_pay, bonus, adjust, adjust_reason, total)
    VALUES (sh.id, c.employee_id, c.employee_name, c.pay_type, c.hourly_rate, c.base_salary, c.hours, c.ot_hours,
      c.base_pay, c.ot_pay, c.meal_count, c.meal_pay, c.bonus, adj, CASE WHEN adj = 0 THEN NULL ELSE why END,
      c.base_pay + c.ot_pay + c.meal_pay + c.bonus + adj)
    ON CONFLICT (sheet_id, employee_id) DO UPDATE SET employee_name=EXCLUDED.employee_name, pay_type=EXCLUDED.pay_type,
      hourly_rate=EXCLUDED.hourly_rate, base_salary=EXCLUDED.base_salary, hours=EXCLUDED.hours, ot_hours=EXCLUDED.ot_hours,
      base_pay=EXCLUDED.base_pay, ot_pay=EXCLUDED.ot_pay, meal_count=EXCLUDED.meal_count, meal_pay=EXCLUDED.meal_pay,
      bonus=EXCLUDED.bonus, adjust=EXCLUDED.adjust, adjust_reason=EXCLUDED.adjust_reason, total=EXCLUDED.total;
  END LOOP;
  UPDATE public.payroll_sheets SET
    settings_snapshot=(SELECT to_jsonb(s) - 'id' - 'updated_by' - 'updated_at' FROM public.payroll_settings s),
    bonus_status=(SELECT status FROM public.monthly_bonus_sheets WHERE store_id=_store AND month=_month),
    status=CASE WHEN _submit THEN 'submitted' ELSE 'draft' END,
    prepared_by=auth.uid(), prepared_at=now(), updated_at=now()
  WHERE id=sh.id;
  RETURN sh.id;
END $$;

-- ───────────── decide / reopen (Owner or the store's Partner) ─────────────
CREATE FUNCTION public.brewsip_payroll_decide(_id uuid, _action text, _note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE sh public.payroll_sheets; note text := nullif(btrim(coalesce(_note,'')),'');
BEGIN
  SELECT * INTO sh FROM public.payroll_sheets WHERE id=_id FOR UPDATE;
  IF NOT FOUND OR NOT private.v1_pay_approver(sh.store_id) THEN RAISE EXCEPTION 'Chỉ Owner hoặc Partner được duyệt bảng lương' USING ERRCODE='42501'; END IF;
  IF sh.status<>'submitted' THEN RAISE EXCEPTION 'Bảng lương không còn chờ duyệt'; END IF;
  IF sh.prepared_by=auth.uid() AND NOT private.is_owner() THEN RAISE EXCEPTION 'Không được tự duyệt bảng lương do chính mình lập'; END IF;
  IF _action NOT IN ('approve','request_changes') THEN RAISE EXCEPTION 'Quyết định không hợp lệ'; END IF;
  IF _action<>'approve' AND note IS NULL THEN RAISE EXCEPTION 'Cần lý do khi yêu cầu chỉnh sửa'; END IF;
  UPDATE public.payroll_sheets SET status=CASE WHEN _action='approve' THEN 'approved' ELSE 'changes_requested' END,
    decided_by=auth.uid(), decided_at=now(), decision_note=note, updated_at=now() WHERE id=_id;
END $$;
CREATE FUNCTION public.brewsip_payroll_reopen(_id uuid, _reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.payroll_sheets WHERE id=_id AND private.v1_pay_approver(store_id)) THEN
    RAISE EXCEPTION 'Chỉ Owner hoặc Partner được mở lại bảng lương' USING ERRCODE='42501';
  END IF;
  IF length(btrim(coalesce(_reason,''))) = 0 THEN RAISE EXCEPTION 'Cần ghi lý do mở lại'; END IF;
  UPDATE public.payroll_sheets SET status='draft', reopened_by=auth.uid(), reopened_at=now(), reopen_reason=btrim(_reason), updated_at=now()
  WHERE id=_id AND status='approved';
  IF NOT FOUND THEN RAISE EXCEPTION 'Chỉ mở lại được bảng lương đã chốt'; END IF;
END $$;

-- ───────────── own payslips ─────────────
CREATE FUNCTION public.brewsip_my_payslips() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT coalesce(jsonb_agg(private.v1_pay_line_json(l) || jsonb_build_object('month', s.month, 'store_name', st.store_name)
    ORDER BY s.month DESC), '[]'::jsonb)
  FROM public.payroll_lines l JOIN public.payroll_sheets s ON s.id=l.sheet_id AND s.status='approved'
  JOIN public.stores st ON st.id=s.store_id
  JOIN public.employees e ON e.id=l.employee_id AND e.user_id=auth.uid()
  WHERE private.is_active_user()
$$;

CREATE FUNCTION public.brewsip_payroll_contract() RETURNS int LANGUAGE sql IMMUTABLE SET search_path='' AS $$ SELECT 19 $$;

REVOKE ALL ON FUNCTION private.v1_payroll_lock_guard(), private.v1_pay_admin(uuid), private.v1_pay_approver(uuid), private.v1_pay_visible(uuid),
  private.v1_payroll_compute(uuid,text), private.v1_pay_line_json(public.payroll_lines) FROM PUBLIC, anon, authenticated, service_role;
DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['brewsip_payroll_settings()','brewsip_payroll_settings_save(numeric,numeric,numeric)',
    'brewsip_payroll_month(uuid,text)','brewsip_payroll_save(uuid,text,jsonb,boolean)','brewsip_payroll_decide(uuid,text,text)',
    'brewsip_payroll_reopen(uuid,text)','brewsip_my_payslips()','brewsip_payroll_contract()'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
  END LOOP;
END $$;
